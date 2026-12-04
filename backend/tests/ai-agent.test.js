/**
 * The AI farm agent (migration 068, docs/AGENT-PLAN.md).
 *
 * The rules worth guarding:
 *  1. The record cannot be rewritten: agent steps are append-only; an action's
 *     proposal and reason never change, and only a pending approval may move,
 *     once, to its outcome. Deleting the parcel still cleans everything up.
 *  2. Tasks may carry the source 'ai_agent'; the agent can raise a task's
 *     priority with the change on the task's history.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const taskService = require('../src/modules/tasks/task.service');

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
