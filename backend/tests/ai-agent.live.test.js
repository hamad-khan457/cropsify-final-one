/**
 * The AI farm agent end to end with the REAL model: by hand only (it calls Gemini).
 * Skipped unless AGENT_LIVE_URL names a running assistant service:
 *
 *   AGENT_LIVE_URL=http://127.0.0.1:18002 AGENT_LIVE_TOKEN=<its service token> \
 *     npx jest --runInBand --forceExit tests/ai-agent.live.test.js
 *
 * A throwaway farm (deleted afterwards): a wheat parcel with a manager, 18 mm of rain
 * yesterday, dry days ahead and an irrigation task due tomorrow. An admin simulates
 * the rain trigger through the API, the queue job runs it through the service and the
 * model, and then:
 *  - shadow: the run and every step are recorded, verdicts are kept, nothing changes;
 *  - live:   whatever the policy allowed is carried out (and shows on the task and in
 *            the manager's notifications); an approval waits in the landowner's inbox
 *            and is carried out once on approve.
 * The model decides what to do, so the checks are on the system, and the run is printed.
 * The admin settings are not touched: the two switches are mocked, as in ai-agent.test.js.
 *
 * Without API credits the service can run with LLM_PROVIDER=bridge, a Claude Code subagent
 * answering its requests (ml/assistant-service/scripts/llm_bridge.py). That model is slower:
 *   AGENT_LIVE_MODEL=bridge AGENT_STEP_TIMEOUT_MS=900000 AGENT_LIVE_TIMEOUT_MS=1800000 ...
 * (AGENT_LIVE_MODEL is a pattern the run's model must match; default gemini.)
 */
const crypto = require('crypto');
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const taskService = require('../src/modules/tasks/task.service');
const weatherService = require('../src/modules/weather/weather.service');
const settings = require('../src/modules/settings/settings.service');
const { processAgentRuns } = require('../src/jobs/agent.jobs');

const LIVE = process.env.AGENT_LIVE_URL;
const live = LIVE ? describe : describe.skip;
const TIMEOUT_MS = Number(process.env.AGENT_LIVE_TIMEOUT_MS) || 240000;
jest.setTimeout(TIMEOUT_MS);

const BOUNDARIES = [
  { stage: 'initial', startDay: 0, endDay: 20 }, { stage: 'development', startDay: 20, endDay: 50 },
  { stage: 'mid_season', startDay: 50, endDay: 110 }, { stage: 'late_season', startDay: 110, endDay: 150 },
];
const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];
const today = () => weatherService.karachiDate(new Date());
const day = (n) => weatherService.addDays(today(), n);
const made = [];

async function makeUser(role) {
  const { rows: [u] } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified, lang)
     VALUES ($1,$2,'x',$3,TRUE,'en') RETURNING id, role, email`,
    [`${role} live`, `ai-live-${role}-${crypto.randomUUID()}@example.test`, role]);
  made.push(u.id);
  return { id: u.id, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}
const as = (u) => ({
  get: (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b, headers = {}) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).set(headers).send(b),
});
const realGet = settings.get.bind(settings);
function switches(over) {
  const real = realGet;
  const values = { ai_agent_enabled: true, ai_agent_live: false, ...over };
  return jest.spyOn(settings, 'get').mockImplementation(async (key) => (key in values ? values[key] : real(key)));
}

function print(label, run) {
  console.log(`\n=== ${label}: ${run.status}, ${run.mode}, ${run.rounds} rounds, ${run.model}, ${run.latencyMs} ms\n`
    + `steps: ${run.steps.map((s) => (s.kind === 'model' ? `model#${s.arguments?.round}` : s.tool)).join(' → ')}\n`
    + `actions: ${run.actions.map((a) => `${a.kind} [${a.verdict} → ${a.status}] ${a.summary} | ${a.reason}`).join('\n         ') || 'none'}\n`
    + `summary: ${run.summary}\n${run.error ? `error: ${run.error}\n` : ''}`);
}

live('the agent with the real model', () => {
  let owner; let manager; let admin; let parcelId; let irrigation; let spy;

  beforeAll(async () => {
    process.env.ASSISTANT_SERVICE_URL = LIVE;
    process.env.ASSISTANT_SERVICE_TOKEN = process.env.AGENT_LIVE_TOKEN || '';
    require('../src/utils/assistant.client').breaker.reset();
    owner = await makeUser('landowner');
    manager = await makeUser('manager');
    admin = await makeUser('admin');
    const res = await as(owner).post('/api/v1/parcels',
      { name: 'Live agent field', coordinates: SQUARE, soilType: 'sandy', irrigation: 'canal' });
    if (!res.body.data) throw new Error(`parcel not created: ${JSON.stringify(res.body)}`);
    parcelId = res.body.data.parcel.id;
    await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
    await pool.query(
      `INSERT INTO seasonal_plans (parcel_id, crop_id, crop_name, season, sowing_date, harvest_date, generated_from)
       VALUES ($1, 'wheat', 'Wheat', 'rabi', $2, $3, $4)`,
      [parcelId, day(-26), day(124), JSON.stringify({ stageBoundaries: BOUNDARIES, schedule: 'generic' })]);
    for (let i = -1; i < 7; i += 1) {
      await pool.query(
        `INSERT INTO weather_forecasts (parcel_id, forecast_date, min_c, max_c, rain_mm, rain_probability_pct)
         VALUES ($1, $2, 8, 21, $3, $4)
         ON CONFLICT (parcel_id, forecast_date) DO UPDATE SET rain_mm = $3, rain_probability_pct = $4`,
        [parcelId, day(i), i === -1 ? 18 : 0, i === -1 ? 90 : 5]);
    }
    irrigation = await taskService.createAgentTask({
      parcelId, title: 'First irrigation (crown root stage)', source: 'calendar', priority: 'medium',
      instructions: 'Irrigate 3 inches.', dueAt: new Date(`${day(1)}T09:00:00Z`) });
  });

  afterAll(async () => {
    if (spy) spy.mockRestore();
    if (parcelId) await pool.query('DELETE FROM parcels WHERE id = $1', [parcelId]);
    for (const id of made) await pool.query('DELETE FROM users WHERE id = $1', [id]);
    await pool.end();
  });

  const taskNow = async () => (await pool.query(
    `SELECT to_char((due_at AT TIME ZONE 'Asia/Karachi')::date, 'YYYY-MM-DD') AS due, status, priority,
            (SELECT COUNT(*)::int FROM task_events e WHERE e.task_id = t.id) AS events
       FROM tasks t WHERE id = $1`, [irrigation.id])).rows[0];
  const agentTasks = async () => (await pool.query(
    `SELECT id FROM tasks WHERE parcel_id = $1 AND source = 'ai_agent'`, [parcelId])).rows;

  async function simulateAndRun() {
    const sim = await as(admin).post('/api/v1/admin/agents/simulate',
      { parcelId, trigger: 'heavy_rain', values: { rain_mm: 18, threshold_mm: 10 } });
    expect(sim.status).toBe(202);
    await processAgentRuns({ parcelIds: [parcelId], budgetMs: TIMEOUT_MS - 40000 });
    const run = await as(admin).get(`/api/v1/admin/agents/runs/${sim.body.data.runId}`);
    expect(run.status).toBe(200);
    return run.body.data.run;
  }

  test('shadow: recorded step by step, and nothing on the farm changes', async () => {
    spy = switches({ ai_agent_live: false });
    const before = await taskNow();
    const run = await simulateAndRun();
    print('SHADOW', run);
    expect(run).toMatchObject({ status: 'done', mode: 'shadow', simulated: true });
    expect(run.model).toMatch(new RegExp(process.env.AGENT_LIVE_MODEL || 'gemini'));
    expect(run.steps.filter((s) => s.kind === 'model').length).toBeGreaterThanOrEqual(1);
    expect(run.steps.some((s) => s.tool === 'get_tasks' || s.tool === 'get_weather')).toBe(true);
    for (const a of run.actions) expect(['shadow', 'refused']).toContain(a.status);
    expect(await taskNow()).toEqual(before);
    expect(await agentTasks()).toEqual([]);
    spy.mockRestore(); spy = null;
  });

  test('live: what the policy allows is done, an approval waits and is carried out once', async () => {
    if (spy) spy.mockRestore();
    spy = switches({ ai_agent_live: true });
    const before = await taskNow();
    const run = await simulateAndRun();
    print('LIVE', run);
    expect(run).toMatchObject({ status: 'done', mode: 'live' });
    for (const a of run.actions) expect(['done', 'awaiting_approval', 'refused', 'failed']).toContain(a.status);

    const done = run.actions.filter((a) => a.status === 'done');
    if (done.some((a) => a.kind === 'update_task')) {
      const after = await taskNow();
      expect(after.due !== before.due || after.priority !== before.priority || after.events > before.events).toBe(true);
    }
    if (done.some((a) => a.kind === 'create_task')) expect((await agentTasks()).length).toBeGreaterThan(0);
    if (done.length) {
      const { rows } = await pool.query(
        `SELECT type FROM notifications WHERE user_id IN ($1, $2) ORDER BY created_at`, [manager.id, owner.id]);
      console.log('notifications:', rows.map((r) => r.type).join(', '));
      expect(rows.length).toBeGreaterThan(0);
    }

    const inbox = await as(owner).get(`/api/v1/agents/inbox?parcelId=${parcelId}`);
    expect(inbox.status).toBe(200);
    const pending = inbox.body.data.pending;
    console.log(`inbox: ${pending.length} waiting, ${inbox.body.data.recent.length} recent`);
    if (pending.length) {
      const key = crypto.randomUUID();
      const first = await as(owner).post(`/api/v1/agents/actions/${pending[0].id}/approve`, {}, { 'Idempotency-Key': key });
      console.log('approve:', first.status, first.body.message);
      expect([200, 409]).toContain(first.status);  // 409: the task changed (stale) or the time ran out
      const again = await as(owner).post(`/api/v1/agents/actions/${pending[0].id}/approve`, {}, { 'Idempotency-Key': key });
      expect(again.status).toBe(first.status);       // the same key: answered once, not done twice
    }
  });
});
