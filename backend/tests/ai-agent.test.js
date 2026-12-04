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
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const taskService = require('../src/modules/tasks/task.service');
const weatherService = require('../src/modules/weather/weather.service');
const policy = require('../src/modules/agents/agents.policy');
const tools = require('../src/modules/agents/agents.tools');
const { Refs } = require('../src/modules/agents/agents.refs');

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

async function makeParcel(name, { withManager = true } = {}) {
  const landowner = await makeUser('landowner');
  const res = await as(landowner).post('/api/v1/parcels',
    { name, coordinates: SQUARE, soilType: 'sandy', irrigation: 'canal' });
  const id = res.body.data.parcel.id;
  if (withManager) {
    await as(landowner).post('/api/v1/managers/assignments', { parcelId: id, managerId: manager.id });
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
