/**
 * The AI farm agent's tools (docs/AGENT-PLAN.md section 3): five that read a
 * parcel and four that propose changes.
 *
 * Each entry: name, description and JSON-schema parameters (what the model is
 * offered), `write`, `parse(args, ctx)` (hand-written checks; throws ToolInputError
 * with what to fix) and `run(ctx, input)` (a compact, JSON-able result).
 *
 * Read results carry worked-out numbers (due_in_days, used_pct, stage_day) and
 * the data's age, so the model copies figures instead of computing them, and
 * every record is a reference (t1, u1) from ctx.refs, never an id or a name.
 *
 * Write tools never change anything themselves: they describe the change and
 * hand it to ctx.propose(action), which applies the policy and records it
 * (agents.actions.js). The model gets back the verdict: done, awaiting_approval,
 * refused (with why) or shadow.
 *
 * ctx: { parcel, refs, today, now, cache: Map, managers: [userId], propose(action) }
 */
const repo = require('./agents.repository');
const policy = require('./agents.policy');
const weatherService = require('../weather/weather.service');
const financeService = require('../finance/finance.service');
const satelliteService = require('../satellite/satellite.service');

class ToolInputError extends Error {}

const ISO_DATE = '^[0-9]{4}-[0-9]{2}-[0-9]{2}$';
const MAX_DUE_AHEAD_DAYS = 30;
const num = (v, digits = 1) => (v == null ? null : Number(Number(v).toFixed(digits)));
const clip = (text, n) => {
  const s = String(text || '').replace(/\s+/g, ' ').trim();
  return s.length > n ? `${s.slice(0, n - 1)}…` : s;
};
const days = (from, to) => (from && to ? policy.daysBetween(from, to) : null);

// ---------------------------------------------------------------------------
// Argument checks shared by the write tools
// ---------------------------------------------------------------------------

function text(args, key, { required = false, max = 300, min = 1 } = {}) {
  const value = args[key];
  if (value == null || value === '') {
    if (required) throw new ToolInputError(`\`${key}\` is required`);
    return null;
  }
  if (typeof value !== 'string') throw new ToolInputError(`\`${key}\` must be text`);
  const s = value.trim();
  if (s.length < min) throw new ToolInputError(`\`${key}\` is too short`);
  if (s.length > max) throw new ToolInputError(`\`${key}\` must be at most ${max} characters`);
  return s;
}

function dueDate(args, ctx, key = 'due_date', { required = false } = {}) {
  const value = text(args, key, { required, max: 10 });
  if (value == null) return null;
  if (!new RegExp(ISO_DATE).test(value) || Number.isNaN(Date.parse(`${value}T00:00:00Z`))) {
    throw new ToolInputError(`\`${key}\` must be a date as YYYY-MM-DD`);
  }
  if (value < ctx.today) throw new ToolInputError(`\`${key}\` is before today (${ctx.today})`);
  if (days(ctx.today, value) > MAX_DUE_AHEAD_DAYS) {
    throw new ToolInputError(`\`${key}\` is more than ${MAX_DUE_AHEAD_DAYS} days ahead`);
  }
  return value;
}

async function taskRef(args, ctx, key = 'task') {
  const ref = text(args, key, { required: true, max: 10 });
  const id = ctx.refs.resolve(ref, 'task');
  if (!id) throw new ToolInputError(`\`${key}\` "${ref}" is not a task reference from get_tasks`);
  const task = await repo.agentTask(ctx.parcel.id, id);
  if (!task) throw new ToolInputError(`task ${ref} is not on this parcel`);
  return { ...task, ref: ctx.refs.ref('task', task.id) };
}

/** Both languages, so each person reads their own; neither may be left out. */
function texts(args, { required }) {
  const textEn = text(args, 'text_en', { required, max: 400 });
  const textUr = text(args, 'text_ur', { required: required || Boolean(textEn), max: 400 });
  if (textUr && !textEn) throw new ToolInputError('`text_en` is required with `text_ur`');
  return { textEn, textUr };
}

const reasonOf = (args) => text(args, 'reason', { required: true, max: 300, min: 8 });

// ---------------------------------------------------------------------------
// Read tools
// ---------------------------------------------------------------------------

async function cached(ctx, key, load) {
  if (!ctx.cache.has(key)) ctx.cache.set(key, await load());
  return ctx.cache.get(key);
}

async function getTasks(ctx) {
  const rows = await repo.agentTasks(ctx.parcel.id);
  const tasks = rows.map((t) => {
    const open = !policy.TERMINAL.has(t.status);
    const dueIn = days(ctx.today, t.due);
    return {
      ref: ctx.refs.ref('task', t.id),
      title: clip(t.title, 120),
      category: policy.categoryOf(t),
      source: t.source,
      status: t.status,
      priority: t.priority,
      due: t.due,
      due_in_days: dueIn,
      overdue: Boolean(open && t.due && dueIn < 0),
      assigned_to: ctx.refs.ref('user', t.assigned_to),
      instructions: clip(t.instructions, 200) || null,
      history: (t.events || []).map((e) => ({ action: e.action, on: e.on_date, note: clip(e.note, 120) || null })),
    };
  });
  const open = tasks.filter((t) => !policy.TERMINAL.has(t.status));
  return {
    today: ctx.today,
    open_count: open.length,
    overdue_count: open.filter((t) => t.overdue).length,
    tasks,
    note: 'Closed tasks are the last 14 days. A rule agent\'s task (source satellite, weather, disease, calendar) '
      + 'is improved with update_task, never duplicated.',
  };
}

async function getWeather(ctx) {
  const yesterday = weatherService.addDays(ctx.today, -1);
  const [rows, alerts, advice, irrigation] = await Promise.all([
    repo.agentWeatherDays(ctx.parcel.id, yesterday, weatherService.addDays(ctx.today, 6)),
    repo.agentOpenAlerts(ctx.parcel.id, ctx.today),
    weatherService.advisoryForParcel(ctx.parcel.id).catch(() => null),
    weatherService.irrigationPlanForParcel(ctx.parcel.id).catch(() => null),
  ]);
  if (!rows.length) return { available: false, why: 'no weather stored for this parcel yet' };
  const past = rows.find((r) => r.date === yesterday);
  const ahead = rows.filter((r) => r.date >= ctx.today).map((r) => ({
    date: r.date, in_days: days(ctx.today, r.date), min_c: num(r.min_c), max_c: num(r.max_c),
    rain_mm: num(r.rain_mm), rain_chance_pct: r.rain_probability_pct, wind_kmh: num(r.wind_kmh, 0),
    condition: r.condition || null,
  }));
  const plan = irrigation?.result;
  const next = plan?.status === 'ok' ? (plan.days || []).find((d) => d.action === 'irrigate') : null;
  return {
    today: ctx.today,
    rain_yesterday_mm: past ? num(past.rain_mm) : null,
    rain_next_7_days_mm: num(ahead.reduce((s, d) => s + (d.rain_mm || 0), 0)),
    hottest_next_7_days_c: ahead.length ? Math.max(...ahead.map((d) => d.max_c ?? -99)) : null,
    days: ahead,
    open_alerts: alerts.map((a) => ({ type: a.event_type, severity: a.severity, date: a.date, headline: clip(a.headline, 120) })),
    advisory: (advice?.advisories || []).slice(0, 5).map((a) => ({
      kind: a.kind, severity: a.severity, title: clip(a.title, 120), detail: clip(a.detail, 200) || null })),
    next_watering: next ? { date: next.date, in_days: days(ctx.today, next.date), amount_mm: num(next.water?.grossMm),
                            why: clip(next.reason, 160) || null }
      : { date: null, why: clip(plan?.message, 160) || (ctx.parcel.irrigation === 'rainwater' ? 'rainfed parcel' : 'no watering needed in the next 7 days') },
  };
}

function band(ndvi) {
  if (ndvi == null) return null;
  if (ndvi >= satelliteService.HEALTHY_FROM) return 'healthy';
  if (ndvi >= satelliteService.STRESS_NDVI) return 'moderate';
  return 'stressed';
}

async function getSatellite(ctx) {
  const { latest, usable, zones } = await repo.agentSatellite(ctx.parcel.id);
  if (!latest) return { available: false, why: 'no satellite pass for this parcel yet' };
  if (!usable) {
    return { available: false, latest_pass: latest.acquired_on, latest_status: latest.status,
             why: 'no clear satellite pass yet (cloud)' };
  }
  const age = days(usable.acquired_on, ctx.today);
  return {
    as_of: usable.acquired_on,
    age_days: age,
    stale: age > satelliteService.STALE_AFTER_DAYS,
    ndvi: num(usable.ndvi_mean, 2),
    ndmi: num(usable.ndmi_mean, 2),
    band: band(num(usable.ndvi_mean, 2)),
    stressed_pct: num(usable.stressed_pct),
    cloudier_pass_after: latest.acquired_on !== usable.acquired_on ? latest.acquired_on : null,
    zones: zones.map((z) => ({
      zone: z.zone_no, area_ha: num(z.area_ha, 2), ndvi: num(z.mean_ndvi, 2), ndmi: num(z.mean_ndmi, 2),
      ndvi_drop_pct: num(z.ndvi_drop_pct), severity: z.severity, likely_cause: z.likely_cause || null,
      confirmed: z.confirmed, task: ctx.refs.ref('task', z.task_id), task_status: z.task_status || null,
    })),
    note: `NDVI from ${satelliteService.HEALTHY_FROM} is healthy, below ${satelliteService.STRESS_NDVI} stressed. `
      + 'A zone with a task already has the rule agent\'s investigation.',
  };
}

async function getBudget(ctx) {
  const budgets = await financeService.listBudgets(ctx.parcel.owner_id, { parcelId: ctx.parcel.id });
  const b = budgets[0];
  if (!b) return { budget: null, over_budget: false, note: 'the landowner set no budget for this parcel' };
  return {
    budget: clip(b.name || b.season || 'season budget', 60),
    allocated_pkr: b.amount_pkr,
    approved_spend_pkr: b.spent_pkr,
    pending_pkr: b.pending_pkr,
    remaining_pkr: b.remaining_pkr,
    used_pct: b.utilisation_pct,
    used_if_pending_approved_pct: b.projected_pct,
    alert_at_pct: b.alert_threshold_pct,
    over_alert: b.over_threshold,
    over_budget: b.amount_pkr > 0 && b.spent_pkr >= b.amount_pkr,
  };
}

async function getCropPlan(ctx) {
  const [plan, stage] = await Promise.all([
    repo.agentPlan(ctx.parcel.id, ctx.today),
    weatherService.cropStageOn(ctx.parcel.id, ctx.today),
  ]);
  if (!plan) return { plan: null, note: 'no crop season is running on this parcel' };
  const growing = stage && stage.startDay != null && !['before_sowing', 'after_harvest'].includes(stage.stage);
  const upcoming = plan.activities.filter((a) => a.date >= ctx.today).slice(0, 5);
  const overdue = plan.activities.filter((a) => a.date < ctx.today && a.status === 'pending').slice(0, 3);
  const activity = (a) => ({
    title: clip(a.title, 120), type: a.activity_type, stage: a.stage, date: a.date,
    in_days: days(ctx.today, a.date), status: a.status, task: ctx.refs.ref('task', a.task_id),
    guide_steps: clip(a.details, 300) || null,
  });
  return {
    crop: plan.crop_name,
    season: plan.season,
    sowing_date: plan.sowing_date,
    harvest_date: plan.harvest_date,
    season_day: stage ? stage.offset + 1 : null,
    season_days_total: days(plan.sowing_date, plan.harvest_date),
    days_to_harvest: days(ctx.today, plan.harvest_date),
    stage: stage?.stage || null,
    stage_day: growing ? stage.offset - stage.startDay + 1 : null,
    stage_days_total: growing ? stage.endDay - stage.startDay : null,
    area_acres: num(plan.area_acres, 2),
    guide: plan.schedule === 'crop_guide'
      ? { title: clip(plan.guide_title, 120), borrowed_from_province: plan.guide_borrowed_from || null }
      : { title: null, note: 'generic schedule: no department guide for this crop' },
    next_activities: upcoming.map(activity),
    overdue_activities: overdue.map(activity),
    note: 'An activity with a task is already on the manager\'s list: do not create it again.',
  };
}

// ---------------------------------------------------------------------------
// Write tools
// ---------------------------------------------------------------------------

const WRITE_RESULT = 'Answers {status: done | awaiting_approval | refused | shadow, why}.';

const TOOLS = [
  {
    name: 'get_tasks',
    write: false,
    description: 'The parcel\'s open tasks and those closed in the last 14 days: reference, title, category, '
      + 'source (who made it), status, priority, due date, due_in_days, overdue, assignee reference and the '
      + 'last 3 history events. Read this before any write.',
    parameters: { type: 'object', properties: {}, additionalProperties: false },
    parse: () => ({}),
    run: (ctx) => cached(ctx, 'get_tasks', () => getTasks(ctx)),
  },
  {
    name: 'get_weather',
    write: false,
    description: 'Rain recorded yesterday, the next 7 days (min/max °C, rain mm and chance, wind), open weather '
      + 'alerts, the crop advisory and the next watering the irrigation plan calls for.',
    parameters: { type: 'object', properties: {}, additionalProperties: false },
    parse: () => ({}),
    run: (ctx) => cached(ctx, 'get_weather', () => getWeather(ctx)),
  },
  {
    name: 'get_satellite',
    write: false,
    description: 'The latest clear satellite pass: NDVI (crop vigour), NDMI (canopy moisture), band, date, '
      + 'age_days and stale, and the stressed zones with their investigation task if any.',
    parameters: { type: 'object', properties: {}, additionalProperties: false },
    parse: () => ({}),
    run: (ctx) => cached(ctx, 'get_satellite', () => getSatellite(ctx)),
  },
  {
    name: 'get_budget',
    write: false,
    description: 'The parcel\'s season budget in PKR: allocated, approved spend, pending claims, remaining, '
      + 'used_pct, the alert level and whether it is over budget.',
    parameters: { type: 'object', properties: {}, additionalProperties: false },
    parse: () => ({}),
    run: (ctx) => cached(ctx, 'get_budget', () => getBudget(ctx)),
  },
  {
    name: 'get_crop_plan',
    write: false,
    description: 'The crop season: crop, sowing and harvest dates, the current growth stage with stage_day of '
      + 'stage_days_total, and the next activities with the crop guide\'s steps (and any overdue ones).',
    parameters: { type: 'object', properties: {}, additionalProperties: false },
    parse: () => ({}),
    run: (ctx) => cached(ctx, 'get_crop_plan', () => getCropPlan(ctx)),
  },
  {
    name: 'create_task',
    write: true,
    description: 'Propose a new task for the parcel\'s manager. Only when no open task covers the need '
      + '(improve that one with update_task instead). Check and scouting tasks that cost nothing are made at '
      + `once; anything costing money waits for the landowner. ${WRITE_RESULT}`,
    parameters: {
      type: 'object',
      additionalProperties: false,
      required: ['category', 'title', 'due_date', 'text_en', 'text_ur', 'reason'],
      properties: {
        category: { type: 'string', enum: policy.CATEGORIES },
        title: { type: 'string', maxLength: 120, description: 'Short, in English, e.g. "Scout North field for aphids".' },
        instructions: { type: 'string', maxLength: 600, description: 'What to do, step by step (optional).' },
        due_date: { type: 'string', pattern: ISO_DATE, description: 'YYYY-MM-DD, today or later.' },
        text_en: { type: 'string', maxLength: 400, description: 'The manager\'s instruction in English.' },
        text_ur: { type: 'string', maxLength: 400, description: 'The same instruction in Urdu script.' },
        reason: { type: 'string', maxLength: 300, description: 'One sentence for the landowner, numbers copied from the tools.' },
      },
    },
    async parse(args, ctx) {
      const category = text(args, 'category', { required: true, max: 20 });
      if (!policy.CATEGORIES.includes(category)) {
        throw new ToolInputError(`\`category\` must be one of: ${policy.CATEGORIES.join(', ')}`);
      }
      return {
        kind: 'create_task', category,
        title: text(args, 'title', { required: true, max: 120, min: 3 }),
        instructions: text(args, 'instructions', { max: 600 }),
        dueDate: dueDate(args, ctx, 'due_date', { required: true }),
        ...texts(args, { required: true }),
        reason: reasonOf(args),
      };
    },
    run: (ctx, action) => ctx.propose(action),
  },
  {
    name: 'update_task',
    write: true,
    description: 'Change one task: move its due date, change its priority, add a note with context to its '
      + 'history, or reassign it to another manager of the parcel. Give only what changes. Moving by up to 3 '
      + `days, raising a priority and notes are done at once; the rest waits for the landowner. ${WRITE_RESULT}`,
    parameters: {
      type: 'object',
      additionalProperties: false,
      required: ['task', 'reason'],
      properties: {
        task: { type: 'string', description: 'A task reference from get_tasks, e.g. t2.' },
        due_date: { type: 'string', pattern: ISO_DATE, description: 'New due date, YYYY-MM-DD.' },
        priority: { type: 'string', enum: ['low', 'medium', 'high'] },
        add_note: { type: 'string', maxLength: 500, description: 'Context for whoever does the task, in English.' },
        reassign_to: { type: 'string', description: 'A user reference of another manager.' },
        text_en: { type: 'string', maxLength: 400, description: 'Optional message to the manager about the change.' },
        text_ur: { type: 'string', maxLength: 400, description: 'The same message in Urdu script.' },
        reason: { type: 'string', maxLength: 300, description: 'One sentence for the landowner, numbers copied from the tools.' },
      },
    },
    async parse(args, ctx) {
      const task = await taskRef(args, ctx);
      const priority = text(args, 'priority', { max: 10 });
      if (priority && !['low', 'medium', 'high'].includes(priority)) {
        throw new ToolInputError('`priority` must be low, medium or high');
      }
      let reassignTo = null;
      const who = text(args, 'reassign_to', { max: 10 });
      if (who) {
        reassignTo = ctx.refs.resolve(who, 'user');
        if (!reassignTo || !ctx.managers.includes(reassignTo)) {
          throw new ToolInputError(`\`reassign_to\` "${who}" is not a manager of this parcel`);
        }
        if (reassignTo === task.assigned_to) throw new ToolInputError(`the task is already assigned to ${who}`);
      }
      const action = {
        kind: 'update_task', task, category: policy.categoryOf(task),
        dueDate: dueDate(args, ctx), priority, note: text(args, 'add_note', { max: 500 }), reassignTo,
        ...texts(args, { required: false }), reason: reasonOf(args),
      };
      if (!action.dueDate && !action.priority && !action.note && !action.reassignTo) {
        throw new ToolInputError('give at least one of due_date, priority, add_note, reassign_to');
      }
      return action;
    },
    run: (ctx, action) => ctx.propose(action),
  },
  {
    name: 'cancel_task',
    write: true,
    description: 'Propose cancelling a task that is no longer needed (rain made a watering pointless; '
      + `scouting after harvest). Always waits for the landowner's approval. ${WRITE_RESULT}`,
    parameters: {
      type: 'object',
      additionalProperties: false,
      required: ['task', 'reason'],
      properties: {
        task: { type: 'string', description: 'A task reference from get_tasks.' },
        text_en: { type: 'string', maxLength: 400, description: 'Optional message to the manager, English.' },
        text_ur: { type: 'string', maxLength: 400, description: 'The same message in Urdu script.' },
        reason: { type: 'string', maxLength: 300, description: 'One sentence for the landowner, numbers copied from the tools.' },
      },
    },
    async parse(args, ctx) {
      const task = await taskRef(args, ctx);
      return { kind: 'cancel_task', task, category: policy.categoryOf(task),
               ...texts(args, { required: false }), reason: reasonOf(args) };
    },
    run: (ctx, action) => ctx.propose(action),
  },
  {
    name: 'notify',
    write: true,
    description: 'Send an information-only message to the parcel\'s manager or its landowner (no task). '
      + `Each reads it in their own language. At most a few a day per parcel. ${WRITE_RESULT}`,
    parameters: {
      type: 'object',
      additionalProperties: false,
      required: ['to', 'text_en', 'text_ur', 'reason'],
      properties: {
        to: { type: 'string', enum: ['manager', 'landowner'] },
        text_en: { type: 'string', maxLength: 400 },
        text_ur: { type: 'string', maxLength: 400, description: 'The same message in Urdu script.' },
        reason: { type: 'string', maxLength: 300, description: 'Why it is worth sending, for the record.' },
      },
    },
    async parse(args) {
      const to = text(args, 'to', { required: true, max: 10 });
      if (!['manager', 'landowner'].includes(to)) throw new ToolInputError('`to` must be manager or landowner');
      return { kind: 'notify', to, category: null, ...texts(args, { required: true }), reason: reasonOf(args) };
    },
    run: (ctx, action) => ctx.propose(action),
  },
];

const BY_NAME = new Map(TOOLS.map((t) => [t.name, t]));

/** What the assistant service is sent: name, description, parameters, write. */
const specs = () => TOOLS.map(({ name, description, parameters, write }) => ({ name, description, parameters, write }));

module.exports = { TOOLS, BY_NAME, specs, ToolInputError, getTasks, getWeather, getSatellite, getBudget, getCropPlan };
