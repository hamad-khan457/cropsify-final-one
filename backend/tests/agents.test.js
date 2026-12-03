/**
 * The four farm agents (migration 064).
 *
 * The rules worth guarding:
 *  1. Disease response (ER27): a confident danger scan on a parcel logs a risk,
 *     gives the manager a treatment task linked to the scan and alerts the
 *     landowner — and nothing happens on a guess, a warning, a crop mismatch, a
 *     scan with no parcel, a second scan of a disease already being treated, or
 *     with the agent switched off. A scan for a satellite task is noted on it.
 *  2. Irrigation: the plan's watering goes on the calendar as the manager's
 *     task when the shortfall is near, once, and never on a rainfed parcel or
 *     against a satellite reading that says the canopy is wet.
 *  3. Disease early warning: weather that favours the crop's disease gives the
 *     manager a scouting task, once a week at most.
 *  4. Recovery verification: a patch marked fixed is judged on the next clear
 *     pass — recovered, not recovered, or unreadable — once, append-only.
 *
 * Each job runs with `parcelIds`, so nothing here touches other farms in the
 * shared development database.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const weatherService = require('../src/modules/weather/weather.service');
const taskService = require('../src/modules/tasks/task.service');
const riskService = require('../src/modules/risks/risk.service');
const settings = require('../src/modules/settings/settings.service');
const { runIrrigationAgent, runDiseaseWatch, verifySatelliteRecoveries } = require('../src/jobs/agent.jobs');
const { decide } = require('../src/modules/agents/agents.irrigation');
const { judge } = require('../src/modules/agents/agents.verify');

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];

const RUST = {
  disease: 'Wheat Yellow Rust',
  rawLabel: 'wheat__yellow_rust',
  confidence: 91.4,
  status: 'danger',
  crop: 'wheat',
  top5: [
    { disease: 'Wheat Yellow Rust', raw_label: 'wheat__yellow_rust', confidence: 91.4, status: 'danger' },
    { disease: 'Wheat Brown Rust', raw_label: 'wheat__brown_rust', confidence: 5.1, status: 'warning' },
  ],
};

const WHEAT = {
  id: 'wheat', name_en: 'Wheat',
  kc: { initial: 0.4, mid: 1.15, end: 0.3 },
  rooting_depth_m: { min: 1.5, max: 1.8 },
  depletion_fraction_p: 0.55,
};
const BOUNDARIES = [
  { stage: 'initial', startDay: 0, endDay: 20 },
  { stage: 'development', startDay: 20, endDay: 50 },
  { stage: 'mid_season', startDay: 50, endDay: 110 },
  { stage: 'late_season', startDay: 110, endDay: 150 },
];

const today = () => weatherService.karachiDate(new Date());
const day = (n) => weatherService.addDays(today(), n);

let owner; let manager; let stranger;
const made = [];

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} agent`, `agent-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  made.push(u.id);
  return { id: u.id, role: u.role, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:  (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

/**
 * A parcel with its own landowner (a plan allows only so many parcels per
 * landowner), with the shared `manager` assigned unless told otherwise.
 */
async function makeParcel(name, { withManager = true, irrigation = 'canal' } = {}) {
  const landowner = await makeUser('landowner');
  const res = await as(landowner).post('/api/v1/parcels',
    { name, coordinates: SQUARE, soilType: 'sandy', irrigation });
  const id = res.body.data.parcel.id;
  if (withManager) {
    await as(landowner).post('/api/v1/managers/assignments', { parcelId: id, managerId: manager.id });
  }
  return { id, owner: landowner };
}

/** A wheat season 60 days in (mid-season), last watered 10 days ago. */
async function seedSeason(parcelId, { et0 = 5, humidity = null, minC = 12, maxC = 24 } = {}) {
  const { rows: [p] } = await pool.query(
    `INSERT INTO seasonal_plans (parcel_id, crop_id, crop_name, season, sowing_date, harvest_date,
                                 generated_from)
     VALUES ($1, 'wheat', 'Wheat', 'rabi', $2, $3, $4) RETURNING id`,
    [parcelId, day(-60), day(90), JSON.stringify({ stageBoundaries: BOUNDARIES })]);
  await pool.query(
    `INSERT INTO plan_activities (plan_id, activity_type, title, scheduled_date, original_date, status)
     VALUES ($1, 'irrigation', 'Second irrigation', $2, $2, 'done')`, [p.id, day(-10)]);
  for (let i = -10; i < 7; i += 1) {
    await pool.query(
      `INSERT INTO weather_forecasts (parcel_id, forecast_date, min_c, max_c, mean_c, humidity_pct,
                                      rain_mm, et0_mm)
       VALUES ($1, $2, $3, $4, $5, $6, 0, $7)
       ON CONFLICT (parcel_id, forecast_date) DO UPDATE
         SET min_c = $3, max_c = $4, mean_c = $5, humidity_pct = $6, rain_mm = 0, et0_mm = $7`,
      [parcelId, day(i), minC, maxC, (minC + maxC) / 2, humidity, et0]);
  }
  return p.id;
}

const tasksOn = async (parcelId) => (await pool.query(
  `SELECT id, title, source, scan_id, assigned_to, priority, instructions FROM tasks
   WHERE parcel_id = $1 ORDER BY created_at`, [parcelId])).rows;
const risksOn = async (parcelId) => (await pool.query(
  `SELECT id, source, risk_type, severity, status, task_id, details, resolved_by, resolution_note
   FROM risk_log WHERE parcel_id = $1 ORDER BY detected_at`, [parcelId])).rows;
const notesTo = async (userId, type) => (await pool.query(
  'SELECT title, body FROM notifications WHERE user_id = $1 AND type = $2', [userId, type])).rows;

beforeAll(async () => {
  [owner, manager, stranger] = await Promise.all(['landowner', 'manager', 'landowner'].map(makeUser));
});

afterAll(async () => {
  for (const id of made) await pool.query('DELETE FROM users WHERE id = $1', [id]);
  await pool.end();
});

// ---------------------------------------------------------------------------
// 1. Disease response
// ---------------------------------------------------------------------------

describe('agent 1 — disease response (ER27)', () => {
  let parcelId; let plotOwner;
  beforeAll(async () => { ({ id: parcelId, owner: plotOwner } = await makeParcel('Disease plot')); });

  it('turns a confident danger scan into a risk, a treatment task and the landowner’s alert', async () => {
    const res = await as(manager).post('/api/v1/scan/predict', { ...RUST, parcelId });
    expect(res.status).toBe(200);
    expect(res.body.agent).toMatchObject({ action: 'treatment_task' });
    expect(res.body.agent.task_id).toBeTruthy();

    const [task] = await tasksOn(parcelId);
    expect(task).toMatchObject({ id: res.body.agent.task_id, source: 'disease', scan_id: res.body.id,
                                 assigned_to: manager.id, priority: 'high',
                                 title: 'Treat Wheat Yellow Rust' });
    expect(task.instructions).toMatch(/91% confidence on wheat/);
    expect(task.instructions).toMatch(/Wheat Brown Rust \(5%\)/);

    const [risk] = await risksOn(parcelId);
    expect(risk).toMatchObject({ source: 'disease', risk_type: 'wheat__yellow_rust', severity: 'high',
                                 status: 'assigned', task_id: task.id });
    expect(risk.details).toMatchObject({ scanId: res.body.id, confidence: 91.4 });

    // The manager scanned, so it is the landowner who must hear (ER27).
    const alerts = await notesTo(plotOwner.id, 'disease_detected');
    expect(alerts.map((n) => n.title)).toContain('Disease plot: Wheat Yellow Rust detected');
    expect(await notesTo(manager.id, 'disease_detected')).toHaveLength(0);
  });

  it('joins the open problem on a second scan of the same disease instead of a second task', async () => {
    const before = await tasksOn(parcelId);
    const res = await as(plotOwner).post('/api/v1/scan/predict', { ...RUST, parcelId, confidence: 88 });
    expect(res.body.agent).toMatchObject({ action: 'already_open', task_id: before[0].id });
    expect(await tasksOn(parcelId)).toHaveLength(before.length);
    expect(await risksOn(parcelId)).toHaveLength(1);
  });

  it.each([
    ['a guess below the low-confidence threshold', { confidence: 41 }],
    ['a warning, not a danger', { status: 'warning', rawLabel: 'wheat__leaf_spot', disease: 'Leaf Spot' }],
    ['a result the phone flagged as a crop mismatch', { rawLabel: 'wheat__blast', disease: 'Wheat Blast',
                                                        cropMismatch: true }],
  ])('does nothing on %s', async (_label, overrides) => {
    const { id: p, owner: o } = await makeParcel(`Quiet ${Math.random().toString(36).slice(2, 6)}`);
    const res = await as(o).post('/api/v1/scan/predict', { ...RUST, parcelId: p, ...overrides });
    expect(res.status).toBe(200);
    expect(res.body.agent).toBeNull();
    expect(await tasksOn(p)).toHaveLength(0);
    expect(await risksOn(p)).toHaveLength(0);
  });

  it('does nothing for a scan with no parcel', async () => {
    const res = await as(owner).post('/api/v1/scan/predict', RUST);
    expect(res.status).toBe(200);
    expect(res.body.agent).toBeNull();
  });

  it('does nothing when an admin has switched it off', async () => {
    const { id: p, owner: o } = await makeParcel('Switched off');
    const real = settings.get;
    const spy = jest.spyOn(settings, 'get')
      .mockImplementation(async (key) => (key === 'disease_agent_enabled' ? false : real(key)));
    try {
      const res = await as(o).post('/api/v1/scan/predict', { ...RUST, parcelId: p });
      expect(res.body.agent).toBeNull();
      expect(await risksOn(p)).toHaveLength(0);
    } finally {
      spy.mockRestore();
    }
  });

  describe('a scan taken for a satellite task (M3 FE-3)', () => {
    let satParcel; let satTask;
    beforeAll(async () => {
      ({ id: satParcel } = await makeParcel('Satellite plot'));
      satTask = await taskService.createAgentTask({
        parcelId: satParcel, title: 'Investigate stressed patch', instructions: 'Go and look.',
        priority: 'high', source: 'satellite',
      });
    });

    const events = async () => (await pool.query(
      "SELECT note FROM task_events WHERE task_id = $1 AND action = 'zone_scanned'", [satTask.id])).rows;

    it('notes a healthy reading on the task and raises nothing', async () => {
      const res = await as(manager).post('/api/v1/scan/predict', {
        ...RUST, parcelId: satParcel, taskId: satTask.id,
        status: 'healthy', disease: 'Healthy', rawLabel: 'wheat__healthy', confidence: 95,
      });
      expect(res.status).toBe(200);
      expect(res.body.agent).toMatchObject({ action: 'noted', task_id: null });
      const [e] = await events();
      expect(e.note).toMatch(/the leaf read healthy \(95%\)/);
      const { rows } = await pool.query('SELECT task_id FROM scans WHERE id = $1', [res.body.id]);
      expect(rows[0].task_id).toBe(satTask.id);
      expect((await tasksOn(satParcel)).map((t) => t.source)).toEqual(['satellite']);
    });

    it('raises the treatment task from a confirmed disease and says so on the satellite task', async () => {
      const res = await as(manager).post('/api/v1/scan/predict',
        { ...RUST, parcelId: satParcel, taskId: satTask.id });
      expect(res.body.agent.action).toBe('treatment_task');
      const notes = (await events()).map((e) => e.note);
      expect(notes.some((n) => /A treatment task was raised/.test(n))).toBe(true);
      const [risk] = await risksOn(satParcel);
      expect(risk.details.satelliteTaskId).toBe(satTask.id);
    });

    it('refuses a task from another parcel as a field error', async () => {
      const { id: other, owner: o } = await makeParcel('Elsewhere');
      const res = await as(o).post('/api/v1/scan/predict', { ...RUST, parcelId: other, taskId: satTask.id });
      expect(res.status).toBe(422);
      expect(res.body.errors[0].field).toBe('taskId');
    });

    it('refuses a task id with no parcel', async () => {
      const res = await as(owner).post('/api/v1/scan/predict', { ...RUST, taskId: satTask.id });
      expect(res.status).toBe(422);
      expect(res.body.errors[0].field).toBe('parcelId');
    });
  });
});

// ---------------------------------------------------------------------------
// 2. Irrigation
// ---------------------------------------------------------------------------

describe('agent 2 — irrigation', () => {
  const loaders = { cropLoader: async () => WHEAT, sceneLoader: async () => null };

  describe('decide() — the rules on their own', () => {
    const ok = (extra = {}) => ({ status: 'ok', rainfed: false, satellite: null,
                                  next: { date: '2026-03-12', reason: 'short' }, ...extra });
    it('schedules a shortfall within two days, and waits for one further out', () => {
      expect(decide(ok(), '2026-03-10')).toMatchObject({ act: 'schedule', date: '2026-03-12' });
      expect(decide(ok({ next: { date: '2026-03-14' } }), '2026-03-10').act).toBe('skip');
    });
    it('skips with no plan, a rainfed parcel, or nothing to water', () => {
      expect(decide({ status: 'no_plan' }, '2026-03-10').act).toBe('skip');
      expect(decide(ok({ rainfed: true }), '2026-03-10').act).toBe('skip');
      expect(decide(ok({ next: null }), '2026-03-10').act).toBe('skip');
    });
    it('asks for a soil check instead when the satellite saw a wet canopy', () => {
      const wet = ok({ satellite: { agrees: false, reading: 'moist', note: 'check the soil' } });
      expect(decide(wet, '2026-03-10')).toMatchObject({ act: 'check', reason: 'check the soil' });
    });
  });

  it('puts the watering on the calendar as the manager’s task, once', async () => {
    const parcelId = (await makeParcel('Irrigation agent plot')).id;
    await seedSeason(parcelId);

    const first = await runIrrigationAgent({ parcelIds: [parcelId], ...loaders });
    expect(first).toMatchObject({ parcels: 1, scheduled: 1, failed: 0 });
    const tasks = await tasksOn(parcelId);
    expect(tasks).toHaveLength(1);
    expect(tasks[0]).toMatchObject({ source: 'calendar', assigned_to: manager.id });
    expect(tasks[0].title).toMatch(/^Irrigate Irrigation agent plot — ~115 mm$/);

    const again = await runIrrigationAgent({ parcelIds: [parcelId], ...loaders });
    expect(again).toMatchObject({ scheduled: 0, kept: 1 });
    expect(await tasksOn(parcelId)).toHaveLength(1);
  });

  it('leaves a rainfed parcel alone', async () => {
    const parcelId = (await makeParcel('Rainfed plot', { irrigation: 'rainwater' })).id;
    await seedSeason(parcelId);
    const out = await runIrrigationAgent({ parcelIds: [parcelId], ...loaders });
    expect(out).toMatchObject({ skipped: 1, scheduled: 0 });
    expect(await tasksOn(parcelId)).toHaveLength(0);
  });

  it('asks for a soil check, not a watering, when the satellite saw a wet canopy — once', async () => {
    const parcelId = (await makeParcel('Wet canopy plot')).id;
    await seedSeason(parcelId, { et0: 8 }); // past the readily available water today
    const wet = { ...loaders,
                  sceneLoader: async () => ({ acquiredOn: day(-3), ndmiMean: 0.35, ndviMean: 0.6 }) };

    const out = await runIrrigationAgent({ parcelIds: [parcelId], ...wet });
    expect(out).toMatchObject({ checks: 1, scheduled: 0 });
    expect(await tasksOn(parcelId)).toHaveLength(0);
    const [risk] = await risksOn(parcelId);
    expect(risk).toMatchObject({ source: 'agent', risk_type: 'irrigation_check', severity: 'low' });
    expect((await notesTo(manager.id, 'calendar_activity_due')).map((n) => n.title))
      .toContain('Wet canopy plot: check the soil before watering');

    const again = await runIrrigationAgent({ parcelIds: [parcelId], ...wet });
    expect(again.checks).toBe(0);
    expect(await risksOn(parcelId)).toHaveLength(1);
  });
});

// ---------------------------------------------------------------------------
// 3. Disease early warning
// ---------------------------------------------------------------------------

describe('agent 3 — disease early warning', () => {
  it('gives the manager a scouting task when the weather favours the crop’s disease, once a week', async () => {
    const parcelId = (await makeParcel('Rust weather plot')).id;
    // Yellow rust: humidity ≥ 80% at a mean of 10–20 °C, on 2 of the next 3 days.
    await seedSeason(parcelId, { humidity: 88, minC: 9, maxC: 19 });

    const out = await runDiseaseWatch({ parcelIds: [parcelId] });
    expect(out).toMatchObject({ parcels: 1, watches: 1, tasksRaised: 1, failed: 0 });
    const [task] = await tasksOn(parcelId);
    expect(task).toMatchObject({ source: 'weather', assigned_to: manager.id, priority: 'medium',
                                 title: 'Scout for yellow (stripe) rust' });
    expect(task.instructions).toMatch(/A weather risk, not a diagnosis/);
    const [risk] = await risksOn(parcelId);
    expect(risk).toMatchObject({ source: 'weather', risk_type: 'disease_watch', task_id: task.id });

    const again = await runDiseaseWatch({ parcelIds: [parcelId] });
    expect(again).toMatchObject({ watches: 1, tasksRaised: 0, alreadyOpen: 1 });
    expect(await tasksOn(parcelId)).toHaveLength(1);
  });

  it('stays quiet in dry weather and on a parcel with no season', async () => {
    const dry = (await makeParcel('Dry plot')).id;
    await seedSeason(dry, { humidity: 40 });
    const bare = (await makeParcel('No season plot')).id;
    const out = await runDiseaseWatch({ parcelIds: [dry, bare] });
    expect(out).toMatchObject({ parcels: 1, watches: 0, tasksRaised: 0 });
    expect(await tasksOn(dry)).toHaveLength(0);
  });
});

// ---------------------------------------------------------------------------
// 4. Satellite recovery verification
// ---------------------------------------------------------------------------

describe('agent 4 — satellite recovery verification', () => {
  describe('judge() — the thresholds on their own', () => {
    it('calls a patch back above 0.40 recovered', () => {
      expect(judge({ patch_pixels: 9, patch_ndvi: 0.52, rest_pixels: 20, rest_ndvi: 0.7,
                     baseline_ndvi: 0.2 }).outcome).toBe('recovered');
    });
    it('calls a patch that blends into a low field recovered', () => {
      expect(judge({ patch_pixels: 9, patch_ndvi: 0.3, rest_pixels: 20, rest_ndvi: 0.33 }).outcome)
        .toBe('recovered');
    });
    it('calls a patch still low against a green field not recovered', () => {
      expect(judge({ patch_pixels: 9, patch_ndvi: 0.2, rest_pixels: 20, rest_ndvi: 0.7 }).outcome)
        .toBe('not_recovered');
    });
    it('will not read three pixels', () => {
      expect(judge({ patch_pixels: 3, patch_ndvi: 0.2 }).outcome).toBe('unreadable');
    });
  });

  // A 3×3 block of pixel centres in the middle of the parcel is the patch; eight
  // pixels near the corners are the rest of the field.
  const INSIDE = [];
  for (const dx of [-0.0001, 0, 0.0001]) for (const dy of [-0.0001, 0, 0.0001]) INSIDE.push([73.0 + dx, 33.6 + dy]);
  const OUTSIDE = [[72.9992, 33.5992], [72.9992, 33.6008], [73.0008, 33.5992], [73.0008, 33.6008],
                   [72.9994, 33.6], [73.0006, 33.6], [73.0, 33.5994], [73.0, 33.6006]];
  const PATCH = {
    type: 'Polygon',
    coordinates: [[[72.99984, 33.59984], [73.00016, 33.59984], [73.00016, 33.60016],
                   [72.99984, 33.60016], [72.99984, 33.59984]]],
  };

  async function insertScene(parcelId, acquiredOn, { patchNdvi = 0.6, restNdvi = 0.65, status = 'usable',
                                                     inside = INSIDE } = {}) {
    const pixels = status === 'usable'
      ? [...inside.map(([x, y]) => [x, y, patchNdvi, 0.1]), ...OUTSIDE.map(([x, y]) => [x, y, restNdvi, 0.2])]
      : [];
    const { rows } = await pool.query(
      `INSERT INTO satellite_scenes (parcel_id, acquired_on, acquired_at, status, cloud_pct, pixels)
       VALUES ($1, $2, $3, $4, $5, $6) RETURNING id`,
      [parcelId, acquiredOn, `${acquiredOn}T05:55:00Z`, status, status === 'usable' ? 2 : 80,
       JSON.stringify(pixels)]);
    return rows[0].id;
  }

  /**
   * A satellite risk over the patch, detected 10 days ago on a pass where the
   * patch read 0.2, then closed — resolved by the landowner, or (approve: true)
   * its task approved while the entry stays open.
   */
  async function flaggedPatch(name, { approve = false, withSeason = true } = {}) {
    const { id: parcelId, owner: o } = await makeParcel(name);
    if (withSeason) await seedSeason(parcelId);
    const sceneId = await insertScene(parcelId, day(-10), { patchNdvi: 0.2 });
    const risk = await riskService.recordAndAssign({
      parcelId, source: 'satellite', riskType: 'weak_growth', severity: 'high',
      headline: `Stressed patch in ${name}`, detail: 'Test patch', dedupeKey: `test:${parcelId}`,
    }, { taskTitle: 'Investigate stressed patch', priority: 'high' });
    await pool.query(
      `INSERT INTO satellite_zones (parcel_id, scene_id, zone_no, boundary, centroid, area_ha,
         pixel_count, mean_ndvi, severity, likely_cause, confirmed, confirmation, risk_id)
       VALUES ($1, $2, 1, ST_Multi(ST_SetSRID(ST_GeomFromGeoJSON($3), 4326)),
               ST_SetSRID(ST_MakePoint(73.0, 33.6), 4326), 0.09, 9, 0.2, 'high', 'weak_growth',
               TRUE, 'test', $4)`,
      [parcelId, sceneId, JSON.stringify(PATCH), risk.id]);
    if (approve) {
      await pool.query(
        "UPDATE tasks SET status = 'approved', approved_at = NOW() - INTERVAL '2 days' WHERE id = $1",
        [risk.task_id]);
    } else {
      await riskService.resolve(o.id, risk.id, { note: 'Watered the patch' });
    }
    return { parcelId, riskId: risk.id, taskId: risk.task_id, owner: o };
  }

  const verdictsFor = async (riskId) => (await pool.query(
    `SELECT outcome, reason, patch_ndvi, rest_ndvi, patch_pixels, follow_up_risk_id
     FROM satellite_verifications WHERE risk_id = $1`, [riskId])).rows;

  it('waits while there is no clear pass after the closing — a cloudy one does not count', async () => {
    const { parcelId, riskId } = await flaggedPatch('Waiting plot');
    await insertScene(parcelId, day(1), { status: 'cloudy' });
    const out = await verifySatelliteRecoveries({ parcelIds: [parcelId] });
    expect(out).toMatchObject({ candidates: 1, waiting: 1 });
    expect(await verdictsFor(riskId)).toHaveLength(0);
  });

  it('confirms a recovery and tells both parties, once', async () => {
    const { parcelId, riskId, owner: o } = await flaggedPatch('Recovered plot');
    await insertScene(parcelId, day(1), { patchNdvi: 0.62 });

    const out = await verifySatelliteRecoveries({ parcelIds: [parcelId] });
    expect(out).toMatchObject({ recovered: 1, failed: 0 });
    const [v] = await verdictsFor(riskId);
    expect(v).toMatchObject({ outcome: 'recovered', patch_pixels: 9 });
    expect(Number(v.patch_ndvi)).toBeCloseTo(0.62, 2);
    expect((await notesTo(o.id, 'satellite_verified')).map((n) => n.title))
      .toContain('Recovered plot: the stressed patch has recovered');

    const again = await verifySatelliteRecoveries({ parcelIds: [parcelId] });
    expect(again.candidates).toBe(0);
    expect(await verdictsFor(riskId)).toHaveLength(1);
  });

  it('closes a risk left open after its task was approved, signed by nobody', async () => {
    const { parcelId, riskId } = await flaggedPatch('Approved plot', { approve: true });
    await insertScene(parcelId, day(1), { patchNdvi: 0.55 });
    await verifySatelliteRecoveries({ parcelIds: [parcelId] });
    const risk = (await risksOn(parcelId)).find((r) => r.id === riskId);
    expect(risk).toMatchObject({ status: 'resolved', resolved_by: null });
    expect(risk.resolution_note).toMatch(/^Recovery confirmed by satellite on /);
  });

  it('sends the manager back when the patch is still stressed, and tells the landowner', async () => {
    const { parcelId, riskId, owner: o } = await flaggedPatch('Still stressed plot');
    await insertScene(parcelId, day(1), { patchNdvi: 0.18, restNdvi: 0.7 });

    const out = await verifySatelliteRecoveries({ parcelIds: [parcelId] });
    expect(out).toMatchObject({ not_recovered: 1, failed: 0 });
    const followUp = (await risksOn(parcelId)).find((r) => r.source === 'agent');
    expect(followUp).toMatchObject({ risk_type: 'not_recovered', severity: 'high', status: 'assigned' });
    expect(followUp.details.previousRiskId).toBe(riskId);
    const [v] = await verdictsFor(riskId);
    expect(v).toMatchObject({ outcome: 'not_recovered', follow_up_risk_id: followUp.id });

    const recheck = (await tasksOn(parcelId)).find((t) => t.id === followUp.task_id);
    expect(recheck).toMatchObject({ source: 'satellite', assigned_to: manager.id,
                                    title: 'Re-check the stressed patch' });
    expect((await notesTo(o.id, 'satellite_anomaly')).map((n) => n.title))
      .toContain('Still stressed plot: a patch marked fixed is still stressed');
  });

  it('will not judge a pass with too few pixels over the patch, or a field with no crop', async () => {
    const thin = await flaggedPatch('Thin plot');
    await insertScene(thin.parcelId, day(1), { patchNdvi: 0.18, inside: INSIDE.slice(0, 2) });
    const bare = await flaggedPatch('Bare plot', { withSeason: false });
    await insertScene(bare.parcelId, day(1), { patchNdvi: 0.18 });

    const out = await verifySatelliteRecoveries({ parcelIds: [thin.parcelId, bare.parcelId] });
    expect(out).toMatchObject({ unreadable: 2, not_recovered: 0 });
    expect((await verdictsFor(thin.riskId))[0].reason).toMatch(/Only 2 clear pixel/);
    expect((await verdictsFor(bare.riskId))[0].reason).toMatch(/No crop on the season calendar/);
    expect((await tasksOn(bare.parcelId)).map((t) => t.title)).not.toContain('Re-check the stressed patch');
  });

  it('keeps every verdict append-only at the database', async () => {
    const { parcelId, riskId } = await flaggedPatch('Immutable plot');
    await insertScene(parcelId, day(1), { patchNdvi: 0.62 });
    await verifySatelliteRecoveries({ parcelIds: [parcelId] });
    await expect(pool.query(
      "UPDATE satellite_verifications SET outcome = 'not_recovered' WHERE risk_id = $1", [riskId]))
      .rejects.toThrow(/append-only/);
    await expect(pool.query('DELETE FROM satellite_verifications WHERE risk_id = $1', [riskId]))
      .rejects.toThrow(/append-only/);
  });

  it('never checks a risk the landowner dismissed as not a problem', async () => {
    const { id: parcelId, owner: o } = await makeParcel('Dismissed plot');
    await seedSeason(parcelId);
    const sceneId = await insertScene(parcelId, day(-10), { patchNdvi: 0.2 });
    const risk = await riskService.record({
      parcelId, source: 'satellite', riskType: 'weak_growth', headline: 'Dismissed patch',
      dedupeKey: `test:${parcelId}`,
    });
    await pool.query(
      `INSERT INTO satellite_zones (parcel_id, scene_id, zone_no, boundary, centroid, area_ha,
         pixel_count, mean_ndvi, severity, likely_cause, confirmed, confirmation, risk_id)
       VALUES ($1, $2, 1, ST_Multi(ST_SetSRID(ST_GeomFromGeoJSON($3), 4326)),
               ST_SetSRID(ST_MakePoint(73.0, 33.6), 4326), 0.09, 9, 0.2, 'high', 'weak_growth',
               TRUE, 'test', $4)`,
      [parcelId, sceneId, JSON.stringify(PATCH), risk.id]);
    await riskService.resolve(o.id, risk.id, { status: 'dismissed', note: 'Just shade' });
    await insertScene(parcelId, day(1), { patchNdvi: 0.18 });

    expect((await verifySatelliteRecoveries({ parcelIds: [parcelId] })).candidates).toBe(0);
  });
});

// The stranger exists so nothing above accidentally passes by reaching any parcel.
it('keeps a stranger off the agents’ parcels', async () => {
  const p = (await makeParcel('Private plot')).id;
  const res = await as(stranger).post('/api/v1/scan/predict', { ...RUST, parcelId: p });
  expect(res.status).toBe(404);
});
