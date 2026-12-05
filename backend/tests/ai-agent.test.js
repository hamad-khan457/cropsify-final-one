/**
 * The AI farm agent (migration 068, docs/AGENT-PLAN.md).
 *
 * The rules worth guarding:
 *  1. The record cannot be rewritten: agent steps are append-only; an action's
 *     proposal and reason never change, and only a pending approval may move,
 *     once, to its outcome. Deleting the parcel still cleans everything up.
 *  2. Tasks may carry the source 'ai_agent'; the agent can raise a task's
 *     priority with the change on the task's history.
 *  3. The policy, row by row: what the agent does alone, what waits for the
 *     landowner, what is refused. Cost is read from the words, not the label.
 *  4. The model sees references (t1, u1), never ids or names, and can only
 *     name a record it was shown.
 *  5. The read tools give worked-out numbers: due_in_days, rain yesterday,
 *     stage day, budget used %.
 *  6. A run (model scripted): shadow records and changes nothing; live carries
 *     out what is allowed and tells the manager in their language; a costly
 *     task waits for the landowner, who alone can approve it, once, in time,
 *     and only while the task is as proposed. Nothing identifying is sent.
 *  7. The queue: a trigger queues once a day; triggers within the hour merge.
 *  8. The triggers fire from the real jobs, and a failing hook never breaks
 *     its job; the daily review notices a stage change.
 *  9. The endpoints: run now, the inbox, approve (once, with a key) and
 *     reject, the admin's runs and simulate, end to end through the service.
 */
const http = require('http');
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const taskService = require('../src/modules/tasks/task.service');
const weatherService = require('../src/modules/weather/weather.service');
const policy = require('../src/modules/agents/agents.policy');
const tools = require('../src/modules/agents/agents.tools');
const { Refs } = require('../src/modules/agents/agents.refs');
const settings = require('../src/modules/settings/settings.service');
const queue = require('../src/modules/agents/agents.queue');
const agentActions = require('../src/modules/agents/agents.actions');

const BOUNDARIES = [
  { stage: 'initial', startDay: 0, endDay: 20 },
  { stage: 'development', startDay: 20, endDay: 50 },
  { stage: 'mid_season', startDay: 50, endDay: 110 },
  { stage: 'late_season', startDay: 110, endDay: 150 },
];
const today = () => weatherService.karachiDate(new Date());
const day = (n) => weatherService.addDays(today(), n);

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];

let manager;
const made = [];

async function makeUser(role, { lang = null } = {}) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified, lang)
     VALUES ($1,$2,'x',$3,TRUE,COALESCE($4,'en')) RETURNING id, role, email`,
    [`${role} ai`, `ai-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role, lang],
  );
  const u = rows[0];
  made.push(u.id);
  return { id: u.id, role: u.role, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:  (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

async function makeParcel(name, { withManager = true, managerUser = null } = {}) {
  const landowner = await makeUser('landowner');
  const res = await as(landowner).post('/api/v1/parcels',
    { name, coordinates: SQUARE, soilType: 'sandy', irrigation: 'canal' });
  const id = res.body.data.parcel.id;
  if (withManager) {
    await as(landowner).post('/api/v1/managers/assignments', { parcelId: id, managerId: (managerUser || manager).id });
  }
  return { id, owner: landowner };
}

async function makeRun(parcelId) {
  const { rows: [run] } = await pool.query(
    `INSERT INTO agent_runs (parcel_id, triggers, mode, status)
     VALUES ($1, '[{"type":"manual","reason":"test"}]', 'live', 'done') RETURNING id`, [parcelId]);
  return run.id;
}

async function makeAction(runId, parcelId, { status = 'awaiting_approval', kind = 'cancel_task', taskId = null } = {}) {
  const { rows: [a] } = await pool.query(
    `INSERT INTO agent_actions (run_id, parcel_id, kind, task_id, payload, reason, verdict, status)
     VALUES ($1, $2, $3, $4, '{"task":"t1"}', '18 mm rain fell', 'approval', $5) RETURNING id`,
    [runId, parcelId, kind, taskId, status]);
  return a.id;
}

beforeAll(async () => {
  manager = await makeUser('manager');
});

afterAll(async () => {
  for (const id of made) await pool.query('DELETE FROM users WHERE id = $1', [id]);
  await pool.end();
});

// ---------------------------------------------------------------------------
// 1. The record
// ---------------------------------------------------------------------------

describe('the agent record (migration 068)', () => {
  test('steps are append-only', async () => {
    const parcel = await makeParcel('Steps field');
    const runId = await makeRun(parcel.id);
    const { rows: [step] } = await pool.query(
      `INSERT INTO agent_steps (run_id, seq, kind, tool, ok) VALUES ($1, 1, 'tool', 'get_tasks', TRUE)
       RETURNING id`, [runId]);
    await expect(pool.query('UPDATE agent_steps SET ok = FALSE WHERE id = $1', [step.id]))
      .rejects.toThrow(/append-only/);
    await expect(pool.query('DELETE FROM agent_steps WHERE id = $1', [step.id]))
      .rejects.toThrow(/append-only/);
  });

  test('a proposal never changes; a pending approval moves once to its outcome', async () => {
    const parcel = await makeParcel('Actions field');
    const runId = await makeRun(parcel.id);
    const id = await makeAction(runId, parcel.id);

    await expect(pool.query(`UPDATE agent_actions SET reason = 'other' WHERE id = $1`, [id]))
      .rejects.toThrow(/cannot change/);
    await expect(pool.query(`UPDATE agent_actions SET payload = '{}' WHERE id = $1`, [id]))
      .rejects.toThrow(/cannot change/);
    await expect(pool.query(`UPDATE agent_actions SET status = 'done' WHERE id = $1`, [id]))
      .rejects.toThrow(/only a pending approval/);

    await pool.query(`UPDATE agent_actions SET status = 'rejected', decided_at = NOW() WHERE id = $1`, [id]);
    await expect(pool.query(`UPDATE agent_actions SET status = 'approved' WHERE id = $1`, [id]))
      .rejects.toThrow(/only a pending approval/);
    await expect(pool.query('DELETE FROM agent_actions WHERE id = $1', [id]))
      .rejects.toThrow(/not deleted/);

    const done = await makeAction(runId, parcel.id, { status: 'done', kind: 'notify' });
    await expect(pool.query(`UPDATE agent_actions SET status = 'rejected' WHERE id = $1`, [done]))
      .rejects.toThrow(/only a pending approval/);
  });

  test('an approved new task records the task it made, and nothing else may change it', async () => {
    const parcel = await makeParcel('Approved field');
    const runId = await makeRun(parcel.id);
    const task = await taskService.createAgentTask({ parcelId: parcel.id, title: 'Apply urea',
                                                     source: 'ai_agent', priority: 'medium' });
    const id = await makeAction(runId, parcel.id, { kind: 'create_task' });
    await pool.query(`UPDATE agent_actions SET status = 'approved', task_id = $2 WHERE id = $1`, [id, task.id]);
    const cancel = await makeAction(runId, parcel.id, { taskId: task.id });
    const other = await taskService.createAgentTask({ parcelId: parcel.id, title: 'Other', source: 'ai_agent' });
    await expect(pool.query(`UPDATE agent_actions SET status = 'approved', task_id = $2 WHERE id = $1`,
      [cancel, other.id])).rejects.toThrow(/task of a proposal/);
  });

  test('deleting the task clears the reference; deleting the parcel removes the record', async () => {
    const parcel = await makeParcel('Cascade field');
    const runId = await makeRun(parcel.id);
    const task = await taskService.createAgentTask({ parcelId: parcel.id, title: 'Scout', source: 'ai_agent' });
    const id = await makeAction(runId, parcel.id, { status: 'done', kind: 'update_task', taskId: task.id });
    await pool.query(`INSERT INTO agent_steps (run_id, seq, kind, ok) VALUES ($1, 1, 'model', TRUE)`, [runId]);

    await pool.query('DELETE FROM tasks WHERE id = $1', [task.id]);
    const { rows: [after] } = await pool.query('SELECT task_id, status FROM agent_actions WHERE id = $1', [id]);
    expect(after).toEqual({ task_id: null, status: 'done' });

    await pool.query('DELETE FROM parcels WHERE id = $1', [parcel.id]);
    const { rows } = await pool.query(
      `SELECT (SELECT COUNT(*) FROM agent_runs WHERE id = $1)::int AS runs,
              (SELECT COUNT(*) FROM agent_steps WHERE run_id = $1)::int AS steps,
              (SELECT COUNT(*) FROM agent_actions WHERE run_id = $1)::int AS actions`, [runId]);
    expect(rows[0]).toEqual({ runs: 0, steps: 0, actions: 0 });
  });
});

// ---------------------------------------------------------------------------
// 2. Tasks the agent makes and touches
// ---------------------------------------------------------------------------

describe('agent tasks', () => {
  test("a task may come from the AI agent", async () => {
    const parcel = await makeParcel('Source field');
    const task = await taskService.createAgentTask({ parcelId: parcel.id, title: 'Scout for aphids',
                                                     source: 'ai_agent', priority: 'medium' });
    expect(task.source).toBe('ai_agent');
    expect(task.assigned_to).toBe(manager.id);
  });

  test('raising the priority is logged on the history; a finished task is left alone', async () => {
    const parcel = await makeParcel('Priority field');
    const task = await taskService.createAgentTask({ parcelId: parcel.id, title: 'Spray', source: 'disease',
                                                     priority: 'medium' });
    const updated = await taskService.setAgentTaskPriority(task.id, 'high', '41 °C forecast: spray before 9 AM');
    expect(updated.priority).toBe('high');
    const { rows: events } = await pool.query(
      `SELECT action, note FROM task_events WHERE task_id = $1 AND action = 'priority_changed'`, [task.id]);
    expect(events).toEqual([{ action: 'priority_changed', note: '41 °C forecast: spray before 9 AM' }]);

    await pool.query(`UPDATE tasks SET status = 'cancelled' WHERE id = $1`, [task.id]);
    expect(await taskService.setAgentTaskPriority(task.id, 'low')).toBeNull();
  });
});

// ---------------------------------------------------------------------------
// 3. The policy (pure)
// ---------------------------------------------------------------------------

describe('the policy', () => {
  const T = '2026-12-05';
  const ctx = (over = {}) => ({
    today: T, actionsSoFar: 0, maxActions: 3, notificationsToday: 0, maxNotifications: 3,
    overBudget: false, hasManager: true, openTasks: [], recentActions: [], ...over,
  });
  const create = (over = {}) => ({ kind: 'create_task', category: 'scouting', title: 'Scout for aphids',
                                   instructions: 'Walk the field edges', dueDate: '2026-12-06', ...over });
  const task = (over = {}) => ({ ref: 't1', status: 'pending', priority: 'medium', due: '2026-12-06', ...over });
  const update = (over = {}) => ({ kind: 'update_task', task: task(), ...over });
  const verdict = (a, c = ctx()) => policy.decide(a, c).verdict;

  test('a no-cost check or scouting task is made alone', () => {
    expect(verdict(create())).toBe('auto');
    expect(verdict(create({ category: 'check', title: 'Check the watercourse inlet' }))).toBe('auto');
  });

  test('tasks that cost money wait for the landowner, whatever the model calls them', () => {
    for (const category of ['irrigation', 'spray', 'fertiliser', 'labour', 'other']) {
      expect(verdict(create({ category, title: 'Do it' }))).toBe('approval');
    }
    expect(verdict(create({ category: 'check', title: 'Check and apply urea' }))).toBe('approval');
    expect(verdict(create({ category: 'scouting', title: 'Scout', instructions: 'then spray if needed' }))).toBe('approval');
    expect(verdict(create({ category: 'check', title: 'Check', textUr: 'یوریا ڈالیں' }))).toBe('approval');
    expect(verdict(create({ category: 'check', title: 'Check', textUr: 'مزدور بلائیں' }))).toBe('approval');
    expect(policy.decide(create({ category: 'check', title: 'Hire labour to check' }), ctx()).why).toMatch(/labour/i);
  });

  test('over budget, every new task waits', () => {
    expect(verdict(create(), ctx({ overBudget: true }))).toBe('approval');
  });

  test('a duplicate of an open task is refused with a hint to enrich it', () => {
    const open = [{ ref: 't3', title: 'Investigate stressed patch', source: 'satellite' }];
    const d = policy.decide(create({ category: 'check', title: 'Check the low NDVI area' }), ctx({ openTasks: open }));
    expect(d).toMatchObject({ verdict: 'refused', hint: expect.stringContaining('enrich t3') });
    // check and scouting are one family
    expect(verdict(create({ category: 'scouting' }), ctx({ openTasks: open }))).toBe('refused');
    // another category is not a duplicate
    expect(verdict(create({ category: 'spray', title: 'Spray' }), ctx({ openTasks: open }))).toBe('approval');
  });

  test("no inspection beside the disease agent's open task: the problem is confirmed", () => {
    const open = [{ ref: 't6', title: 'Wheat yellow rust', source: 'disease' }];
    const d = policy.decide(create({ title: 'Scout for yellow rust' }), ctx({ openTasks: open }));
    expect(d).toMatchObject({ verdict: 'refused', hint: expect.stringContaining('t6') });
    expect(verdict(create({ category: 'check', title: 'Check the rust patch' }), ctx({ openTasks: open }))).toBe('refused');
    // it does not block other work; with no disease task open, an inspection is made alone
    expect(verdict(create({ category: 'irrigation', title: 'Irrigate' }), ctx({ openTasks: open }))).toBe('approval');
    expect(verdict(create())).toBe('auto');
  });

  test("the agent's own proposal in the last week counts as a duplicate, unless it was turned down", () => {
    const recent = [{ kind: 'create_task', category: 'scouting', status: 'awaiting_approval' }];
    expect(verdict(create(), ctx({ recentActions: recent }))).toBe('refused');
    expect(verdict(create(), ctx({ recentActions: [{ ...recent[0], status: 'rejected' }] }))).toBe('auto');
  });

  test('due-date moves: up to 3 days alone, more with approval, never into the past', () => {
    expect(verdict(update({ dueDate: '2026-12-09' }))).toBe('auto');        // +3
    expect(verdict(update({ dueDate: '2026-12-10' }))).toBe('approval');    // +4
    expect(verdict(update({ dueDate: '2026-12-04' }))).toBe('refused');     // past
    expect(verdict(update({ dueDate: '2026-12-06' }))).toBe('refused');     // no change
    expect(verdict(update({ task: task({ due: null }), dueDate: '2026-12-07' }))).toBe('approval');
  });

  test('raising a priority and adding a note are alone; lowering and reassigning need approval', () => {
    expect(verdict(update({ priority: 'high' }))).toBe('auto');
    expect(verdict(update({ priority: 'low' }))).toBe('approval');
    expect(verdict(update({ priority: 'medium' }))).toBe('refused');
    expect(verdict(update({ note: 'No rain for 9 days: check the watercourse first.' }))).toBe('auto');
    expect(verdict(update({ reassignTo: 'u-2' }))).toBe('approval');
    // the strictest part decides the whole change
    expect(verdict(update({ priority: 'high', dueDate: '2026-12-12' }))).toBe('approval');
    expect(verdict(update({ priority: 'high', dueDate: '2026-12-01' }))).toBe('refused');
  });

  test('cancelling always needs approval; a finished task cannot be touched', () => {
    expect(verdict({ kind: 'cancel_task', task: task() })).toBe('approval');
    for (const status of ['approved', 'cancelled', 'done']) {
      expect(verdict({ kind: 'cancel_task', task: task({ status }) })).toBe('refused');
      expect(verdict(update({ task: task({ status }), note: 'x' }))).toBe('refused');
    }
    expect(verdict({ kind: 'cancel_task', task: null })).toBe('refused');
  });

  test('messages are alone up to the daily cap, and only to someone who exists', () => {
    expect(verdict({ kind: 'notify', to: 'manager' })).toBe('auto');
    expect(verdict({ kind: 'notify', to: 'landowner' }, ctx({ notificationsToday: 3 }))).toBe('refused');
    expect(verdict({ kind: 'notify', to: 'manager' }, ctx({ hasManager: false }))).toBe('refused');
  });

  test('the action limit refuses a fourth action, and there is no tool for money', () => {
    expect(verdict(create(), ctx({ actionsSoFar: 3 }))).toBe('refused');
    expect(verdict({ kind: 'approve_expense' })).toBe('refused');
  });

  test('categories come from the words, then from the rule agent that made the task', () => {
    expect(policy.categoryOf({ title: 'Second irrigation' })).toBe('irrigation');
    expect(policy.categoryOf({ title: 'یوریا کی دوسری قسط' })).toBe('fertiliser');
    expect(policy.categoryOf({ title: 'Investigate patch 2', source: 'satellite' })).toBe('check');
    expect(policy.categoryOf({ title: 'Wheat yellow rust', source: 'disease' })).toBe('spray');
    // Named fertilisers and amendments (found by the bridge evaluation: zinc sulphate was "other").
    expect(policy.categoryOf({ title: 'Apply zinc sulphate (10 kg per acre)' })).toBe('fertiliser');
    expect(policy.categoryOf({ title: 'Gypsum for the saline patch' })).toBe('fertiliser');
    expect(policy.costWord('Check whether the field needs zinc')).toBe('zinc');
    // The title decides; the instructions only when the title names no work.
    expect(policy.categoryOf({ title: 'Inspect 0.40 ha stressed patch', source: 'satellite',
                               instructions: 'Walk to the marked patch; water stress is likely.' })).toBe('check');
    expect(policy.categoryOf({ title: 'Rice blast', source: 'disease',
                               instructions: 'Spray tricyclazole 120 g per acre.' })).toBe('spray');
    expect(policy.categoryOf({ title: 'Field 2', instructions: 'Irrigate 3 inches.' })).toBe('irrigation');
  });

  test('the policy summary the model reads says which wins: short moves are alone, over budget all waits', () => {
    const text = policy.summary({ maxActions: 3, maxNotifications: 3 });
    expect(text).toMatch(/move of up to 3 days is done alone for any task/);
    expect(text).toMatch(/over its budget, every new task, even a check, waits for the landowner/);
    // The policy itself agrees: an irrigation task moved 2 days is alone; a check over budget waits.
    const t1 = { ref: 't1', status: 'pending', priority: 'medium', due: '2026-12-08' };
    expect(verdict({ kind: 'update_task', task: t1, dueDate: '2026-12-10' }, ctx({ openTasks: [] }))).toBe('auto');
    expect(verdict(create({ category: 'check', title: 'Look at the patch' }), ctx({ overBudget: true, openTasks: [] })))
      .toBe('approval');
  });
});

// ---------------------------------------------------------------------------
// 4. References
// ---------------------------------------------------------------------------

describe('references', () => {
  test('one reference per record, resolved only for its own kind', () => {
    const refs = new Refs();
    const a = '11111111-1111-1111-1111-111111111111';
    expect(refs.ref('task', a)).toBe('t1');
    expect(refs.ref('task', a)).toBe('t1');
    expect(refs.ref('task', 'other')).toBe('t2');
    expect(refs.ref('user', a)).toBe('u1');
    expect(refs.ref('user', null)).toBeNull();
    expect(refs.resolve('T1', 'task')).toBe(a);
    expect(refs.resolve('t1', 'user')).toBeNull();
    expect(refs.resolve('t9', 'task')).toBeNull();
  });
});

// ---------------------------------------------------------------------------
// 5. The read tools
// ---------------------------------------------------------------------------

describe('the read tools', () => {
  let parcel; let ctx;

  beforeAll(async () => {
    parcel = await makeParcel('Tools field');
    const { rows: [plan] } = await pool.query(
      `INSERT INTO seasonal_plans (parcel_id, crop_id, crop_name, season, sowing_date, harvest_date, generated_from)
       VALUES ($1, 'wheat', 'Wheat', 'rabi', $2, $3, $4) RETURNING id`,
      [parcel.id, day(-61), day(89), JSON.stringify({ stageBoundaries: BOUNDARIES, schedule: 'generic' })]);
    await pool.query(
      `INSERT INTO plan_activities (plan_id, activity_type, title, details, stage, scheduled_date, original_date)
       VALUES ($1, 'fertilisation', 'Second urea dose', 'Broadcast 1 bag urea per acre after irrigation.',
               'mid_season', $2, $2)`, [plan.id, day(2)]);
    for (let i = -1; i < 7; i += 1) {
      await pool.query(
        `INSERT INTO weather_forecasts (parcel_id, forecast_date, min_c, max_c, rain_mm, rain_probability_pct)
         VALUES ($1, $2, 10, $3, $4, 40)
         ON CONFLICT (parcel_id, forecast_date) DO UPDATE SET max_c = $3, rain_mm = $4`,
        [parcel.id, day(i), i === 3 ? 41 : 24, i === -1 ? 18 : 0]);
    }
    await taskService.createAgentTask({ parcelId: parcel.id, title: 'Irrigate North field', source: 'calendar',
                                        priority: 'medium', dueAt: new Date(`${day(1)}T09:00:00Z`) });
    const late = await taskService.createAgentTask({ parcelId: parcel.id, title: 'Spray for aphids',
      source: 'disease', priority: 'medium', dueAt: new Date(`${day(-2)}T09:00:00Z`) });
    await taskService.addAgentNote(late.id, { action: 'zone_scanned', note: 'aphids seen on 3 plants' });
    const repo = require('../src/modules/agents/agents.repository');
    ctx = { parcel: await repo.agentParcel(parcel.id), refs: new Refs(), today: today(), cache: new Map(),
            managers: [manager.id] };
  });

  test('get_tasks: references, due_in_days, overdue and history, and no ids or names', async () => {
    const out = await tools.BY_NAME.get('get_tasks').run(ctx);
    expect(out.open_count).toBe(2);
    expect(out.overdue_count).toBe(1);
    const spray = out.tasks.find((t) => t.title === 'Spray for aphids');
    expect(spray).toMatchObject({ category: 'spray', source: 'disease', due_in_days: -2, overdue: true,
                                  assigned_to: 'u1' });
    expect(spray.history[0]).toMatchObject({ action: 'zone_scanned', note: 'aphids seen on 3 plants' });
    expect(out.tasks.find((t) => t.title === 'Irrigate North field')).toMatchObject({ category: 'irrigation', due_in_days: 1 });
    const text = JSON.stringify(out);
    expect(text).not.toContain(manager.id);
    expect(text).not.toContain(parcel.id);
    expect(text).not.toContain('manager ai');
  });

  test('get_weather: rain yesterday, the hottest day ahead, the 7 days', async () => {
    const out = await tools.BY_NAME.get('get_weather').run(ctx);
    expect(out.rain_yesterday_mm).toBe(18);
    expect(out.hottest_next_7_days_c).toBe(41);
    expect(out.days[0]).toMatchObject({ date: today(), in_days: 0, rain_chance_pct: 40 });
    expect(out.days).toHaveLength(7);
  });

  test('get_crop_plan: the stage with its day count and the guide steps of what comes next', async () => {
    const out = await tools.BY_NAME.get('get_crop_plan').run(ctx);
    expect(out).toMatchObject({ crop: 'Wheat', stage: 'mid_season', season_day: 62, stage_day: 12,
                                stage_days_total: 60, days_to_harvest: 89, season_days_total: 150 });
    expect(out.next_activities[0]).toMatchObject({ title: 'Second urea dose', in_days: 2,
                                                   guide_steps: expect.stringContaining('1 bag urea') });
  });

  test('get_budget and get_satellite say plainly when there is nothing', async () => {
    expect(await tools.BY_NAME.get('get_budget').run(ctx)).toMatchObject({ budget: null, over_budget: false });
    expect(await tools.BY_NAME.get('get_satellite').run(ctx)).toMatchObject({ available: false });
  });

  test('a write call can only name a task it was shown, on this parcel', async () => {
    const update = tools.BY_NAME.get('update_task');
    await expect(update.parse({ task: 't9', reason: 'rain fell yesterday', add_note: 'x' }, ctx))
      .rejects.toThrow(/not a task reference/);
    const parsed = await update.parse({ task: 't1', priority: 'high', reason: '18 mm rain fell yesterday' }, ctx);
    expect(parsed).toMatchObject({ kind: 'update_task', priority: 'high', task: { ref: 't1' } });
    await expect(update.parse({ task: 't1', reason: '18 mm rain fell yesterday' }, ctx))
      .rejects.toThrow(/at least one/);
    await expect(update.parse({ task: 't1', due_date: day(-1), reason: '18 mm rain fell yesterday' }, ctx))
      .rejects.toThrow(/before today/);
    await expect(tools.BY_NAME.get('create_task').parse({ category: 'check', title: 'Check', due_date: day(1),
      text_en: 'Check the inlet', reason: 'rain fell yesterday' }, ctx)).rejects.toThrow(/text_ur/);
  });
});

// ---------------------------------------------------------------------------
// 6. Runs, with the model scripted
// ---------------------------------------------------------------------------

/** settings.get with the agent switched on (shadow unless live) and anything else as defined. */
function agentSettings(over = {}) {
  const real = settings.get.bind(settings);
  const values = { ai_agent_enabled: true, ai_agent_live: false, ...over };
  // async, like the real one: a forgotten await would read a Promise as "on"
  return jest.spyOn(settings, 'get').mockImplementation(async (key) => (key in values ? values[key] : real(key)));
}

/**
 * A scripted model: each round answers with the next entry; an entry may be a
 * function of the request (to read a task reference out of the transcript).
 * Every request is kept in `sent`.
 */
function scripted(...rounds) {
  const sent = [];
  let n = 0;
  const step = async (body) => {
    sent.push(JSON.parse(JSON.stringify(body)));
    const entry = rounds[n] ?? { type: 'done', summary: 'Nothing else to do.' };
    n += 1;
    const out = typeof entry === 'function' ? entry(body) : entry;
    return { model: 'scripted', prompt_version: 'agent-v1', usage: { prompt: 10, completion: 5 }, latency_ms: 1, ...out };
  };
  return { step, sent };
}

const calls = (...list) => ({ type: 'tool_calls', calls: list.map((c, i) => ({ id: `c${Math.random()}${i}`, ...c })) });
/** The reference get_tasks gave the task with this title, read from the transcript. */
function refOf(body, title) {
  for (const entry of body.transcript) {
    if (entry.role !== 'tool' || entry.name !== 'get_tasks') continue;
    const hit = JSON.parse(entry.content).tasks.find((t) => t.title === title);
    if (hit) return hit.ref;
  }
  throw new Error(`no task "${title}" in the transcript`);
}

async function runFor(parcelId, step, type = 'heavy_rain', reason = 'rain 18 mm recorded yesterday') {
  const queued = await queue.trigger({ parcelId, type, reason, simulated: true });
  expect(queued).toBeTruthy();
  return queue.processNext({ step, parcelIds: [parcelId] });
}

const actionsOf = async (parcelId) => (await pool.query(
  `SELECT id, kind, category, verdict, status, task_id, reason, payload, expires_at FROM agent_actions
   WHERE parcel_id = $1 ORDER BY created_at`, [parcelId])).rows;
const tasksOn = async (parcelId) => (await pool.query(
  `SELECT id, title, source, assigned_to, priority, instructions FROM tasks WHERE parcel_id = $1 ORDER BY created_at`,
  [parcelId])).rows;
const dueOf = async (taskId) => (await pool.query(
  `SELECT to_char((due_at AT TIME ZONE 'Asia/Karachi')::date, 'YYYY-MM-DD') AS due, status, priority
   FROM tasks WHERE id = $1`, [taskId])).rows[0];
const notesFor = async (userId, type) => (await pool.query(
  'SELECT title, body FROM notifications WHERE user_id = $1 AND type = $2 ORDER BY created_at', [userId, type])).rows;

describe('a run', () => {
  let spy;
  afterEach(() => spy && spy.mockRestore());

  async function rainyParcel(opts) {
    const parcel = await makeParcel(`Rain field ${Math.random().toString(36).slice(2, 6)}`, opts);
    const task = await taskService.createAgentTask({ parcelId: parcel.id, title: 'Irrigate North field',
      source: 'calendar', priority: 'medium', dueAt: new Date(`${day(1)}T04:00:00Z`) });
    return { parcel, task };
  }
  const moveIrrigation = (shift) => (body) => calls({ name: 'update_task', arguments: {
    task: refOf(body, 'Irrigate North field'), due_date: day(1 + shift),
    reason: '18 mm of rain fell yesterday, so the field does not need water yet.',
    text_en: 'Rain fell: irrigate later.', text_ur: 'بارش ہوئی ہے: پانی بعد میں لگائیں۔' } });

  test('in shadow mode the verdict is recorded and nothing changes', async () => {
    spy = agentSettings();
    const { parcel, task } = await rainyParcel();
    const model = scripted(calls({ name: 'get_tasks', arguments: {} }), moveIrrigation(2),
                           { type: 'done', summary: 'Moved the irrigation by 2 days.' });
    const out = await runFor(parcel.id, model.step);
    expect(out).toMatchObject({ status: 'done', summary: 'Moved the irrigation by 2 days.' });

    expect(await actionsOf(parcel.id)).toEqual([expect.objectContaining({ kind: 'update_task', verdict: 'auto', status: 'shadow' })]);
    expect((await dueOf(task.id)).due).toBe(day(1));
    expect(await notesFor(manager.id, 'agent_action')).toEqual([]);

    const { rows: [run] } = await pool.query(
      'SELECT status, mode, rounds, prompt_tokens, model, prompt_version FROM agent_runs WHERE id = $1', [out.runId]);
    expect(run).toEqual({ status: 'done', mode: 'shadow', rounds: 3, prompt_tokens: 30, model: 'scripted',
                          prompt_version: 'agent-v1' });
    const { rows: steps } = await pool.query('SELECT kind, tool, ok FROM agent_steps WHERE run_id = $1 ORDER BY seq',
      [out.runId]);
    expect(steps.map((s) => `${s.kind}:${s.tool || ''}`)).toEqual(['model:', 'tool:get_tasks', 'model:', 'tool:update_task', 'model:']);
    // the model was told the shadow verdict
    const toolResult = JSON.parse(model.sent[2].transcript[3].content);
    expect(toolResult).toMatchObject({ status: 'shadow', would_be: 'done' });
  });

  test('live, a short move is carried out and the manager is told in their own language', async () => {
    spy = agentSettings({ ai_agent_live: true });
    const urduManager = await makeUser('manager', { lang: 'ur' });
    const { parcel, task } = await rainyParcel({ managerUser: urduManager });
    const model = scripted(calls({ name: 'get_tasks', arguments: {} }), moveIrrigation(2));
    await runFor(parcel.id, model.step);

    expect(await actionsOf(parcel.id)).toEqual([expect.objectContaining({ verdict: 'auto', status: 'done', task_id: task.id })]);
    expect((await dueOf(task.id)).due).toBe(day(3));
    const told = await notesFor(urduManager.id, 'agent_action');
    expect(told).toEqual([{ title: 'فارم ایجنٹ', body: 'بارش ہوئی ہے: پانی بعد میں لگائیں۔' }]);
    const { rows: events } = await pool.query(
      `SELECT action, note FROM task_events WHERE task_id = $1 AND action = 'rescheduled'`, [task.id]);
    expect(events[0].note).toMatch(/^AI agent: 18 mm of rain/);
  });

  test('a costly task waits for the landowner, who alone approves it, once', async () => {
    spy = agentSettings({ ai_agent_live: true });
    const { parcel } = await rainyParcel();
    const model = scripted(calls({ name: 'get_tasks', arguments: {} }), calls({ name: 'create_task', arguments: {
      category: 'fertiliser', title: 'Apply urea after the rain', due_date: day(2),
      text_en: 'Broadcast urea once the soil drains.', text_ur: 'زمین خشک ہونے پر یوریا ڈالیں۔',
      reason: 'The guide calls for urea at this stage and 18 mm of rain fell yesterday.' } }));
    await runFor(parcel.id, model.step);

    const [action] = await actionsOf(parcel.id);
    expect(action).toMatchObject({ kind: 'create_task', verdict: 'approval', status: 'awaiting_approval', task_id: null });
    expect(new Date(action.expires_at).getTime()).toBeLessThanOrEqual(Date.now() + 24 * 3600 * 1000 + 1000);
    expect((await tasksOn(parcel.id)).map((t) => t.title)).toEqual(['Irrigate North field']);
    expect(await notesFor(parcel.owner.id, 'agent_approval')).toEqual([
      expect.objectContaining({ body: expect.stringContaining('Apply urea after the rain') })]);

    // the manager can see it but not decide it; a stranger is told it does not exist
    const inbox = await agentActions.inbox(manager.id, { parcelId: parcel.id });
    expect(inbox.pending[0]).toMatchObject({ id: action.id, canDecide: false });
    await expect(agentActions.approve(manager.id, action.id)).rejects.toMatchObject({ statusCode: expect.any(Number) });
    const stranger = await makeUser('landowner');
    await expect(agentActions.approve(stranger.id, action.id)).rejects.toMatchObject({ statusCode: 404 });

    const owners = await agentActions.inbox(parcel.owner.id, { parcelId: parcel.id });
    expect(owners.pending[0]).toMatchObject({ canDecide: true, summary: expect.stringContaining('fertiliser task') });
    const approved = await agentActions.approve(parcel.owner.id, action.id);
    expect(approved.status).toBe('approved');
    const made = (await tasksOn(parcel.id)).find((t) => t.title === 'Apply urea after the rain');
    expect(made).toMatchObject({ source: 'ai_agent', assigned_to: manager.id });
    expect(made.instructions).toContain('Broadcast urea once the soil drains.');
    expect(made.instructions).toContain('Why: The guide calls for urea');
    await expect(agentActions.approve(parcel.owner.id, action.id)).rejects.toMatchObject({ statusCode: 409 });
  });

  test('a duplicate of an open task is refused and the model is told to enrich it', async () => {
    spy = agentSettings({ ai_agent_live: true });
    const { parcel } = await rainyParcel();
    const model = scripted(calls({ name: 'get_tasks', arguments: {} }), calls({ name: 'create_task', arguments: {
      category: 'irrigation', title: 'Water the field', due_date: day(2), text_en: 'Water the field.',
      text_ur: 'کھیت کو پانی دیں۔', reason: 'The crop needs water in mid-season.' } }));
    await runFor(parcel.id, model.step);
    expect(await actionsOf(parcel.id)).toEqual([expect.objectContaining({ verdict: 'refused', status: 'refused' })]);
    expect(JSON.parse(model.sent[2].transcript[3].content)).toMatchObject({
      status: 'refused', hint: expect.stringMatching(/^enrich t\d/) });
  });

  test('an approval is refused once expired, or when the task changed since', async () => {
    spy = agentSettings({ ai_agent_live: true });
    const { parcel, task } = await rainyParcel();
    const cancel = (body) => calls({ name: 'cancel_task', arguments: {
      task: refOf(body, 'Irrigate North field'), reason: '18 mm of rain fell yesterday: no watering needed.' } });
    await runFor(parcel.id, scripted(calls({ name: 'get_tasks', arguments: {} }), cancel).step);
    const [stale] = await actionsOf(parcel.id);
    expect(stale).toMatchObject({ kind: 'cancel_task', status: 'awaiting_approval' });

    await taskService.setAgentTaskPriority(task.id, 'high', 'changed by someone');
    await expect(agentActions.approve(parcel.owner.id, stale.id)).rejects.toMatchObject({
      statusCode: 409, details: { code: 'ACTION_STALE' } });
    expect((await dueOf(task.id)).status).not.toBe('cancelled');

    await runFor(parcel.id, scripted(calls({ name: 'get_tasks', arguments: {} }), cancel).step);
    const fresh = (await actionsOf(parcel.id)).find((a) => a.status === 'awaiting_approval');
    // expiry is written once, when proposed: simulate the clock by settling it as the job would
    await pool.query(`ALTER TABLE agent_actions DISABLE TRIGGER trg_agent_actions_guard`);
    await pool.query(`UPDATE agent_actions SET expires_at = NOW() - INTERVAL '1 minute' WHERE id = $1`, [fresh.id]);
    await pool.query(`ALTER TABLE agent_actions ENABLE TRIGGER trg_agent_actions_guard`);
    await expect(agentActions.approve(parcel.owner.id, fresh.id)).rejects.toMatchObject({
      statusCode: 409, details: { code: 'ACTION_EXPIRED' } });
  });

  test('the service is never sent an id, a name or a phone number', async () => {
    spy = agentSettings();
    const { parcel } = await rainyParcel();
    await pool.query(`UPDATE users SET phone = '+923001234567' WHERE id = $1`, [manager.id]).catch(() => {});
    const model = scripted(calls({ name: 'get_tasks', arguments: {} }, { name: 'get_crop_plan', arguments: {} },
                                 { name: 'get_weather', arguments: {} }));
    await runFor(parcel.id, model.step);
    const everything = JSON.stringify(model.sent);
    for (const secret of [parcel.id, parcel.owner.id, manager.id, 'Rain field', 'manager ai', 'landowner ai',
                          '3001234567', '@example.test']) {
      expect(everything).not.toContain(secret);
    }
    expect(model.sent[0].context[0]).toMatch(/^Parcel p1: /);
    expect(model.sent[0].context[1]).toBe('Manager: u1 (tasks go to u1).');
  });

  const runRow = async (parcelId) => (await pool.query(
    `SELECT id, status, attempts, error, not_before > NOW() + INTERVAL '5 minutes' AS later
     FROM agent_runs WHERE parcel_id = $1`, [parcelId])).rows[0];
  const dueNow = (runId) => pool.query('UPDATE agent_runs SET not_before = NOW() WHERE id = $1', [runId]);

  test('when the model is unavailable the run is tried again later, up to 3 times, and nothing changes', async () => {
    spy = agentSettings({ ai_agent_live: true });
    const { parcel } = await rainyParcel();
    const down = async () => { throw Object.assign(new Error('The assistant is not available'), { statusCode: 503 }); };

    expect(await runFor(parcel.id, down)).toMatchObject({ status: 'retrying' });
    let run = await runRow(parcel.id);
    expect(run).toMatchObject({ status: 'queued', attempts: 1, later: true });
    expect(run.error).toMatch(/attempt 1 of 3/);
    expect(await queue.processNext({ step: down, parcelIds: [parcel.id] })).toBeNull();   // not before its time

    await dueNow(run.id);
    expect(await queue.processNext({ step: down, parcelIds: [parcel.id] })).toMatchObject({ status: 'retrying' });
    await dueNow(run.id);
    expect(await queue.processNext({ step: down, parcelIds: [parcel.id] })).toMatchObject({ status: 'failed' });
    run = await runRow(parcel.id);
    expect(run).toMatchObject({ status: 'failed', attempts: 3 });
    expect(await actionsOf(parcel.id)).toEqual([]);
  });

  test("a retried run's steps follow the first attempt's", async () => {
    spy = agentSettings();
    const { parcel } = await rainyParcel();
    let n = 0;
    const flaky = async (body) => {
      n += 1;
      if (n === 1) return { model: 'scripted', prompt_version: 'agent-v2', ...calls({ name: 'get_tasks', arguments: {} }) };
      if (n === 2) throw Object.assign(new Error("The assistant's language model failed."), { statusCode: 502, code: 'LLM_FAILED' });
      return { model: 'scripted', prompt_version: 'agent-v2', type: 'done', summary: `Checked; ${body.transcript.length} entries.` };
    };
    expect(await runFor(parcel.id, flaky)).toMatchObject({ status: 'retrying' });
    const run = await runRow(parcel.id);
    await dueNow(run.id);
    expect(await queue.processNext({ step: flaky, parcelIds: [parcel.id] })).toMatchObject({ status: 'done' });
    const { rows } = await pool.query('SELECT seq FROM agent_steps WHERE run_id = $1 ORDER BY seq', [run.id]);
    expect(rows.map((r) => r.seq)).toEqual([1, 2, 3]);   // model + get_tasks, then the retry's model round
  });

  test('once something was proposed a failure is final: a retry could do it twice', async () => {
    spy = agentSettings({ ai_agent_live: true });
    const { parcel, task } = await rainyParcel();
    const failed = { type: 'fail' };
    const model = scripted(calls({ name: 'get_tasks', arguments: {} }), moveIrrigation(2), failed);
    const step = async (body) => {
      const out = await model.step(body);
      if (out.type === 'fail') throw Object.assign(new Error("The assistant's language model failed."), { code: 'LLM_FAILED' });
      return out;
    };
    expect(await runFor(parcel.id, step)).toMatchObject({ status: 'failed' });
    expect((await runRow(parcel.id)).status).toBe('failed');
    expect(await actionsOf(parcel.id)).toHaveLength(1);
    expect((await dueOf(task.id)).due).toBe(day(3));          // moved once, and only once
  });

  test('a bad tool call is not retried', async () => {
    spy = agentSettings();
    const { parcel } = await rainyParcel();
    const bad = async () => { throw Object.assign(new Error('unusable tool calls'), { statusCode: 422, code: 'AGENT_BAD_TOOL_CALL' }); };
    expect(await runFor(parcel.id, bad)).toMatchObject({ status: 'failed' });
  });

  test('switched off, nothing queues', async () => {
    spy = agentSettings({ ai_agent_enabled: false });
    const { parcel } = await rainyParcel();
    expect(await queue.trigger({ parcelId: parcel.id, type: 'heavy_rain', reason: 'rain' })).toBeNull();
  });
});

// ---------------------------------------------------------------------------
// 7. The queue
// ---------------------------------------------------------------------------

describe('the queue', () => {
  let spy;
  afterEach(() => spy && spy.mockRestore());

  test('the same trigger queues once a day; others within the hour join the waiting run', async () => {
    spy = agentSettings();
    const parcel = await makeParcel('Queue field');
    const first = await queue.trigger({ parcelId: parcel.id, type: 'heavy_rain', reason: 'rain 18 mm' });
    expect(first).toMatchObject({ merged: false });
    expect(await queue.trigger({ parcelId: parcel.id, type: 'heavy_rain', reason: 'rain 18 mm again' })).toBeNull();
    const second = await queue.trigger({ parcelId: parcel.id, type: 'weather_alert', key: 'storm', reason: 'storm warning' });
    expect(second).toEqual({ runId: first.runId, merged: true });

    const { rows } = await pool.query('SELECT triggers, status, not_before > NOW() AS waits FROM agent_runs WHERE parcel_id = $1',
      [parcel.id]);
    expect(rows).toHaveLength(1);
    expect(rows[0].triggers.map((t) => t.type)).toEqual(['heavy_rain', 'weather_alert']);
    expect(rows[0]).toMatchObject({ status: 'queued', waits: true });
    // an event run waits a few minutes, so nothing is due yet
    expect(await queue.processNext({ parcelIds: [parcel.id], step: scripted().step })).toBeNull();
  });

  test('run now goes at once, at most once in ten minutes', async () => {
    spy = agentSettings();
    const parcel = await makeParcel('Manual field');
    const now = new Date('2026-12-05T05:01:00Z');
    expect(await queue.trigger({ parcelId: parcel.id, type: 'manual', reason: 'asked', now })).toBeTruthy();
    expect(await queue.trigger({ parcelId: parcel.id, type: 'manual', reason: 'asked', now: new Date('2026-12-05T05:08:00Z') })).toBeNull();
    const out = await queue.processNext({ parcelIds: [parcel.id], step: scripted({ type: 'done', summary: 'All fine.' }).step });
    expect(out).toMatchObject({ status: 'done', summary: 'All fine.' });
  });
});

// ---------------------------------------------------------------------------
// 8. Triggers and jobs
// ---------------------------------------------------------------------------

describe('triggers', () => {
  const weatherJobs = require('../src/jobs/weather.jobs');
  const agentTriggers = require('../src/modules/agents/agents.triggers');
  let spy;
  afterEach(() => { if (spy) spy.mockRestore(); jest.restoreAllMocks(); });

  const runsOf = async (parcelId) => (await pool.query(
    'SELECT triggers, simulated FROM agent_runs WHERE parcel_id = $1 ORDER BY created_at', [parcelId])).rows;
  const storm = () => ({
    isConfigured: () => true,
    fetchForPoint: async () => ({
      current: { observedAt: new Date(), tempC: 23, humidityPct: 58, windKmh: 14, rainMm: 0, condition: 'rain',
                 conditionCode: 'Rain', raw: {} },
      forecast: [{ forecastDate: day(1), minC: 14, maxC: 27, humidityPct: 90, windKmh: 50, rainMm: 60,
                   rainProbabilityPct: 95, condition: 'heavy rain', conditionCode: 'Rain', raw: {} }],
    }),
  });

  test('a weather alert from the poll queues a run; nothing when the agent is off', async () => {
    const off = await makeParcel('Off storm field');
    await weatherJobs.pollWeather({ parcelIds: [off.id], provider: storm(), cropLoader: async () => null });
    expect(await runsOf(off.id)).toEqual([]);

    spy = agentSettings();
    const parcel = await makeParcel('Storm field');
    const res = await weatherJobs.pollWeather({ parcelIds: [parcel.id], provider: storm(), cropLoader: async () => null });
    expect(res.alertsRaised).toBeGreaterThan(0);
    const [run] = await runsOf(parcel.id);
    expect(run.triggers[0]).toMatchObject({ type: 'weather_alert', reason: expect.stringContaining(day(1)) });
  });

  test('a failing hook leaves the weather job green', async () => {
    spy = agentSettings();
    jest.spyOn(queue, 'trigger').mockRejectedValue(new Error('queue down'));
    const parcel = await makeParcel('Green storm field');
    const res = await weatherJobs.pollWeather({ parcelIds: [parcel.id], provider: storm(), cropLoader: async () => null });
    expect(res).toMatchObject({ polled: 1, failed: 0 });
    expect(res.alertsRaised).toBeGreaterThan(0);
  });

  test("yesterday's rain at the threshold wakes the agent; below it does not", async () => {
    spy = agentSettings({ ai_agent_rain_mm: 10 });
    const wet = await makeParcel('Wet field');
    const dry = await makeParcel('Dry field');
    for (const [p, mm] of [[wet, 18], [dry, 9]]) {
      await pool.query(
        `INSERT INTO weather_forecasts (parcel_id, forecast_date, rain_mm) VALUES ($1, $2, $3)
         ON CONFLICT (parcel_id, forecast_date) DO UPDATE SET rain_mm = $3`, [p.id, day(-1), mm]);
      await agentTriggers.onHeavyRain({ id: p.id });
    }
    expect((await runsOf(wet.id))[0].triggers[0]).toMatchObject({
      type: 'heavy_rain', reason: `rain 18 mm recorded yesterday (${day(-1)}); the threshold is 10 mm` });
    expect(await runsOf(dry.id)).toEqual([]);
  });

  test('the daily review queues once a day and carries a stage change with it', async () => {
    spy = agentSettings({ ai_agent_review_hour_pkt: 6 });
    const parcel = await makeParcel('Review field');
    await pool.query(
      `INSERT INTO seasonal_plans (parcel_id, crop_id, crop_name, season, sowing_date, harvest_date, generated_from)
       VALUES ($1, 'wheat', 'Wheat', 'rabi', $2, $3, $4)`,
      [parcel.id, day(-50), day(100), JSON.stringify({ stageBoundaries: BOUNDARIES })]);
    const before = await agentTriggers.dailyReview({ parcelIds: [parcel.id], now: new Date(`${today()}T00:30:00Z`) });
    expect(before).toMatchObject({ queued: 0, skipped: 'before 6:00 PKT' });

    const out = await agentTriggers.dailyReview({ parcelIds: [parcel.id], force: true });
    expect(out).toMatchObject({ parcels: 1, queued: 1, stageChanges: 1 });
    const again = await agentTriggers.dailyReview({ parcelIds: [parcel.id], force: true });
    expect(again).toMatchObject({ queued: 0, stageChanges: 0 });
    const runs = await runsOf(parcel.id);
    expect(runs).toHaveLength(1);
    expect(runs[0].triggers.map((t) => t.type)).toEqual(['stage_change', 'daily_review']);
    expect(runs[0].triggers[0].reason).toBe('Wheat moved from development to mid-season today (day 51 of the season, day 1 of the stage)');
  });

  test('an overdue escalation and a crossed budget queue runs', async () => {
    spy = agentSettings();
    const parcel = await makeParcel('Escalation field');
    const task = await taskService.createAgentTask({ parcelId: parcel.id, title: 'Spray for aphids', source: 'disease',
      priority: 'medium', dueAt: new Date(Date.now() - 3 * 86400000) });
    await agentTriggers.onTaskOverdue({ ...task, parcel_id: parcel.id }, 24);
    await agentTriggers.onBudgetThreshold(parcel.id, { pct: 84.6, thresholdPct: 80, season: 'rabi 2026' });
    const [run] = await runsOf(parcel.id);
    expect(run.triggers.map((t) => t.reason)).toEqual([
      'the task "Spray for aphids" is still pending, more than 24 hours past its deadline',
      'approved spending reached 85% of the rabi 2026 budget (alert at 80%)']);
  });
});

// ---------------------------------------------------------------------------
// 9. The endpoints, end to end through a stub assistant service
// ---------------------------------------------------------------------------

describe('the endpoints', () => {
  const { processAgentRuns } = require('../src/jobs/agent.jobs');
  let stub; let received; let admin; let spy;

  /** The stub service: read the tasks, then propose a costly task, then finish. */
  function reply(body) {
    const tool = body.transcript.filter((e) => e.role === 'tool');
    if (!tool.length) return { type: 'tool_calls', calls: [{ id: 'a1', name: 'get_tasks', arguments: {} }] };
    if (tool.length === 1) {
      return { type: 'tool_calls', calls: [{ id: 'a2', name: 'create_task', arguments: {
        category: 'spray', title: 'Spray for aphids before the heat', due_date: day(1),
        text_en: 'Spray before 9 AM.', text_ur: 'صبح 9 بجے سے پہلے سپرے کریں۔',
        reason: 'A heatwave alert says 41 °C; spraying before it protects the crop.' } }] };
    }
    return { type: 'done', summary: 'Proposed a spray before the heat; it waits for the landowner.' };
  }

  beforeAll(async () => {
    received = [];
    stub = http.createServer((req, res) => {
      let raw = '';
      req.on('data', (c) => { raw += c; });
      req.on('end', () => {
        const body = JSON.parse(raw || '{}');
        received.push({ url: req.url, token: req.headers['x-service-token'], body });
        res.writeHead(req.url === '/api/v1/agent/step' ? 200 : 404, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ model: 'stub', prompt_version: 'agent-v1', usage: { prompt: 100, completion: 20 },
                                 latency_ms: 5, ...reply(body) }));
      });
    });
    await new Promise((resolve) => stub.listen(0, '127.0.0.1', resolve));
    process.env.ASSISTANT_SERVICE_URL = `http://127.0.0.1:${stub.address().port}`;
    require('../src/utils/assistant.client').breaker.reset();
    admin = await makeUser('admin');
  });

  afterAll(async () => {
    process.env.ASSISTANT_SERVICE_URL = 'http://127.0.0.1:9';
    await new Promise((resolve) => stub.close(resolve));
  });

  afterEach(() => spy && spy.mockRestore());

  test('run now: the parcel\'s people only, once in ten minutes, never when switched off', async () => {
    const parcel = await makeParcel('Run now field');
    spy = agentSettings({ ai_agent_enabled: false });
    const off = await as(parcel.owner).post('/api/v1/agents/run', { parcelId: parcel.id });
    expect(off.status).toBe(409);
    spy.mockRestore();

    spy = agentSettings();
    const first = await as(parcel.owner).post('/api/v1/agents/run', { parcelId: parcel.id });
    expect(first.status).toBe(202);
    expect(first.body.data).toMatchObject({ runId: expect.any(String), live: false });
    expect((await as(manager).post('/api/v1/agents/run', { parcelId: parcel.id })).status).toBe(429);
    const stranger = await makeUser('landowner');
    expect((await as(stranger).post('/api/v1/agents/run', { parcelId: parcel.id })).status).toBe(404);
    expect((await as(parcel.owner).post('/api/v1/agents/run', { parcelId: 'nope' })).status).toBe(422);
  });

  test('simulate → the run goes through the service → approve once with a key', async () => {
    spy = agentSettings({ ai_agent_live: true });
    const parcel = await makeParcel('Demo field');
    const sim = await as(admin).post('/api/v1/admin/agents/simulate',
      { parcelId: parcel.id, trigger: 'weather_alert', values: { severity: 'warning', event: 'heatwave', max_c: 41 } });
    expect(sim.status).toBe(202);

    const tick = await processAgentRuns({ parcelIds: [parcel.id] });
    expect(tick).toMatchObject({ ran: 1, done: 1 });
    expect(received.every((r) => r.url === '/api/v1/agent/step' && r.token === 'test-assistant-token')).toBe(true);
    const last = received[received.length - 1].body;
    expect(last.triggers[0]).toMatchObject({ type: 'weather_alert', reason: 'warning heatwave alert for tomorrow: up to 41 °C' });
    expect(last.tools.map((t) => t.name)).toEqual(['get_tasks', 'get_weather', 'get_satellite', 'get_budget',
      'get_crop_plan', 'create_task', 'update_task', 'cancel_task', 'notify']);

    const runs = await as(admin).get(`/api/v1/admin/agents/runs?parcelId=${parcel.id}`);
    expect(runs.body.data.runs[0]).toMatchObject({ simulated: true, status: 'done', mode: 'live', rounds: 3,
      actions: { auto: 0, approval: 1, refused: 0 }, summary: expect.stringContaining('waits for the landowner') });
    const detail = await as(admin).get(`/api/v1/admin/agents/runs/${sim.body.data.runId}`);
    expect(detail.body.data.run.steps.map((st) => st.tool || st.kind)).toEqual(
      ['model', 'get_tasks', 'model', 'create_task', 'model']);
    expect((await as(parcel.owner).get('/api/v1/admin/agents/runs')).status).toBe(403);

    const inbox = await as(parcel.owner).get(`/api/v1/agents/inbox?parcelId=${parcel.id}`);
    const [pending] = inbox.body.data.pending;
    expect(pending).toMatchObject({ kind: 'create_task', category: 'spray', canDecide: true, simulated: true,
                                    reason: expect.stringContaining('41 °C') });

    const url = `/api/v1/agents/actions/${pending.id}/approve`;
    expect((await as(parcel.owner).post(url, {})).status).toBe(422);          // no key
    const key = require('crypto').randomUUID();
    const send = () => request(app).post(url).set('Authorization', `Bearer ${parcel.owner.token}`)
      .set('Idempotency-Key', key).send({});
    const once = await send();
    expect(once.status).toBe(200);
    const twice = await send();
    expect(twice.status).toBe(200);
    expect(twice.headers['idempotent-replay']).toBe('true');
    const { rows } = await pool.query(`SELECT COUNT(*)::int AS n FROM tasks WHERE parcel_id = $1 AND source = 'ai_agent'`,
      [parcel.id]);
    expect(rows[0].n).toBe(1);
    const again = await request(app).post(url).set('Authorization', `Bearer ${parcel.owner.token}`)
      .set('Idempotency-Key', require('crypto').randomUUID()).send({});
    expect(again.status).toBe(409);
    expect((await request(app).post(url).set('Authorization', `Bearer ${manager.token}`)
      .set('Idempotency-Key', require('crypto').randomUUID()).send({})).status).toBe(403);
  });

  test('reject records the decision and does nothing', async () => {
    spy = agentSettings({ ai_agent_live: true });
    const parcel = await makeParcel('Reject field');
    await as(admin).post('/api/v1/admin/agents/simulate', { parcelId: parcel.id, trigger: 'manual' });
    await processAgentRuns({ parcelIds: [parcel.id] });
    const [pending] = (await as(parcel.owner).get(`/api/v1/agents/inbox?parcelId=${parcel.id}`)).body.data.pending;
    const res = await as(parcel.owner).post(`/api/v1/agents/actions/${pending.id}/reject`, { note: 'Too hot to spray' });
    expect(res.status).toBe(200);
    expect(res.body.data.action.status).toBe('rejected');
    const { rows } = await pool.query('SELECT decision_note FROM agent_actions WHERE id = $1', [pending.id]);
    expect(rows[0].decision_note).toBe('Too hot to spray');
    expect((await tasksOn(parcel.id)).filter((t) => t.source === 'ai_agent')).toEqual([]);
  });
});
