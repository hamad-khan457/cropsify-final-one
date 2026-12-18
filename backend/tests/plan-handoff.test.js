/**
 * Accepting a crop hands the season to the parcel's manager.
 *
 *   manager on the parcel -> the plan starts; the next fortnight's activities
 *                            become tasks assigned to them
 *   no manager            -> the plan waits ('awaiting_manager') and the app is told
 *                            to ask for one; it starts by itself when a manager is
 *                            assigned, accepts an invitation, or registers with one
 *
 * Goes through the API from the recommendation onward. A stub HTTP server stands
 * in for the agro service (see prices.test.js), returning a wheat recommendation
 * whose sowing window is open today, so the first activities fall inside the
 * task window.
 */
const http = require('http');
const request = require('supertest');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

let app; let stub; let planRepo; let planService; let planJobs;
let owner; let manager; let otherManager;

const SQUARE = [
  { lat: 31.4190, lng: 73.0790 }, { lat: 31.4190, lng: 73.0810 },
  { lat: 31.4210, lng: 73.0810 }, { lat: 31.4210, lng: 73.0790 },
];

const today = new Date();
const month = today.getUTCMonth() + 1;
const nextMonth = (month % 12) + 1;
const iso = (d) => d.toISOString().slice(0, 10);
const dayFromNow = (n) => {
  const d = new Date();
  d.setUTCDate(d.getUTCDate() + n);
  return iso(d);
};

/** Wheat whose sowing window runs from the start of this month to the end of the next. */
const RESULT = {
  resolution: { district: 'Faisalabad', province: 'Punjab' },
  recommendations: [{
    rank: 1, crop_id: 'wheat', crop_name: 'Wheat', season: 'rabi', match_percent: 88,
    total_growing_period_days: { min: 120, typical: 150, max: 160 },
    water_requirement_mm: { min: 450, max: 650 },
    calendar: {
      sowing_start_month: month, sowing_start_fortnight: 1,
      sowing_end_month: nextMonth, sowing_end_fortnight: 2,
      harvest_start_month: 4, harvest_start_fortnight: 1,
      harvest_end_month: 5, harvest_end_fortnight: 1,
    },
    yield_estimate: { kg_per_acre: 1548, maunds_per_acre: 38.7, method: 'wheat_model' },
  }],
  warnings: [],
  pipeline: { yield_model: { id: 1 } },
};
const WHEAT_CROP = {
  stage_days: {
    initial: { typical: 20 }, development: { typical: 30 },
    mid_season: { typical: 60 }, late_season: { typical: 40 },
  },
  total_growing_period_days: { typical: 150 },
  water_requirement_mm: { min: 450, max: 650 },
};

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} hand-off`, `handoff-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, role: u.role, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:  (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

async function newParcel(name) {
  const res = await as(owner).post('/api/v1/parcels',
    { name, location: 'Faisalabad, Punjab', coordinates: SQUARE });
  expect(res.status).toBe(201);
  return res.body.data.parcel.id;
}

async function acceptWheat(parcelId) {
  const rec = await as(owner).post('/api/v1/recommendations', { parcelId });
  expect(rec.status).toBe(201);
  const res = await as(owner).post(`/api/v1/recommendations/${rec.body.data.recommendation.id}/accept`,
    { cropId: 'wheat' });
  expect(res.status).toBe(200);
  return res.body.data.recommendation;
}

async function tasksOn(parcelId) {
  const { rows } = await pool.query(
    `SELECT id, assigned_to, source, due_at FROM tasks WHERE parcel_id = $1 ORDER BY due_at`,
    [parcelId]);
  return rows;
}

async function notificationTypes(user) {
  const feed = await as(user).get('/api/v1/notifications?unreadOnly=true');
  return feed.body.data.notifications.map((n) => n.type);
}

beforeAll(async () => {
  stub = http.createServer((req, res) => {
    req.resume();
    req.on('end', () => {
      // No crop guide in this stub: the plan uses the generic schedule.
      if (req.url.includes('/activities')) {
        res.writeHead(404, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ detail: 'no activity template' }));
        return;
      }
      const payload = req.url.startsWith('/api/v1/crops/') ? WHEAT_CROP : RESULT;
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(payload));
    });
  });
  await new Promise((resolve) => stub.listen(0, '127.0.0.1', resolve));
  // agro.client reads these when it is first required, so before the app is.
  process.env.AGRO_SERVICE_URL = `http://127.0.0.1:${stub.address().port}`;
  process.env.AGRO_RECOMMEND_TOKEN = 'recommend-token';
  app = require('../src/app');
  planRepo = require('../src/modules/plans/plan.repository');
  planService = require('../src/modules/plans/plan.service');
  planJobs = require('../src/jobs/plan.jobs');
  [owner, manager, otherManager] = await Promise.all(
    ['landowner', 'manager', 'manager'].map(makeUser));
});

afterAll(async () => {
  for (const u of [owner, manager, otherManager]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await new Promise((resolve) => stub.close(resolve));
  await pool.end();
});

describe('accepting with a manager on the parcel', () => {
  it('starts the season and gives the manager the next fortnight of tasks', async () => {
    const parcelId = await newParcel('Managed plot');
    await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });

    const accepted = await acceptWheat(parcelId);
    expect(accepted.planStatus).toBe('active');
    expect(accepted.needsManager).toBe(false);
    expect(accepted.plan.activated_at).not.toBeNull();

    const inWindow = accepted.planActivities.filter((a) => a.scheduled_date <= dayFromNow(14));
    expect(inWindow.length).toBeGreaterThan(0);
    expect(accepted.tasksCreated).toBe(inWindow.length);

    const tasks = await tasksOn(parcelId);
    expect(tasks).toHaveLength(inWindow.length);
    expect(tasks.every((t) => t.assigned_to === manager.id && t.source === 'calendar')).toBe(true);

    const later = (await planRepo.activitiesForPlan(accepted.plan.id))
      .filter((a) => a.scheduled_date > dayFromNow(14));
    expect(later.every((a) => a.status === 'pending' && !a.task_id)).toBe(true);
    expect(await notificationTypes(manager)).toContain('plan_started');
  });
});

describe('accepting with no manager', () => {
  let parcelId; let accepted;

  beforeAll(async () => {
    parcelId = await newParcel('Unmanaged plot');
    accepted = await acceptWheat(parcelId);
  });

  it('saves the plan as waiting, makes no tasks, and asks for a manager', async () => {
    expect(accepted.planStatus).toBe('awaiting_manager');
    expect(accepted.needsManager).toBe(true);
    expect(accepted.tasksCreated).toBe(0);
    expect(accepted.plan.activated_at).toBeNull();
    expect(await tasksOn(parcelId)).toHaveLength(0);
    expect(await notificationTypes(owner)).toContain('plan_awaiting_manager');
  });

  it('holds the parcel: a second acceptance is a conflict, not a second plan', async () => {
    const again = await acceptWheat(parcelId);
    expect(again.plan).toBeNull();
    expect(again.planConflict).toMatch(/waiting for a manager/);
  });

  it('leaves a waiting season to the job, which skips parcels with no manager', async () => {
    const run = await planJobs.assignUpcomingActivities();
    expect(run.created).toBe(0);
    expect(await tasksOn(parcelId)).toHaveLength(0);
  });

  it('starts by itself when a manager is assigned', async () => {
    const res = await as(owner).post('/api/v1/managers/assignments',
      { parcelId, managerId: otherManager.id });
    expect(res.status).toBe(201);
    expect(res.body.data.planStarted.planId).toBe(accepted.plan.id);
    expect(res.body.message).toMatch(/waiting season has started/);

    const plan = await planRepo.findPlanById(accepted.plan.id);
    expect(plan.status).toBe('active');
    expect(plan.activated_at).not.toBeNull();

    const tasks = await tasksOn(parcelId);
    expect(tasks.length).toBe(res.body.data.planStarted.tasksCreated);
    expect(tasks.length).toBeGreaterThan(0);
    expect(tasks.every((t) => t.assigned_to === otherManager.id)).toBe(true);
    expect(await notificationTypes(otherManager)).toContain('plan_started');
  });

  it('keeps the window rolling without ever making a second task', async () => {
    const plan = await planRepo.findPlanById(accepted.plan.id);
    const next = (await planRepo.activitiesForPlan(plan.id)).find((a) => a.status === 'pending');
    await pool.query('UPDATE plan_activities SET scheduled_date = $2 WHERE id = $1',
                     [next.id, dayFromNow(5)]);
    const before = (await tasksOn(parcelId)).length;

    const first = await planJobs.assignUpcomingActivities();
    expect(first.created).toBeGreaterThanOrEqual(1);
    const second = await planJobs.assignUpcomingActivities();
    expect(second.created).toBe(0);

    const after = await tasksOn(parcelId);
    expect(after.length).toBe(before + first.created);
    const { rows } = await pool.query('SELECT status, task_id FROM plan_activities WHERE id = $1',
                                      [next.id]);
    expect(rows[0].status).toBe('task_created');
    expect(after.map((t) => t.id)).toContain(rows[0].task_id);
  });

  it('moves the task too when the weather moves its activity', async () => {
    const plan = await planRepo.findPlanById(accepted.plan.id);
    const withTask = (await planRepo.activitiesForPlan(plan.id))
      .find((a) => a.task_id && ['sowing', 'fertilisation', 'irrigation'].includes(a.activity_type));
    const stormDay = dayFromNow(2);
    await pool.query('UPDATE plan_activities SET scheduled_date = $2, reschedule_reason = NULL WHERE id = $1',
                     [withTask.id, stormDay]);
    await pool.query(
      `INSERT INTO weather_alerts (parcel_id, event_type, severity, forecast_date, headline)
       VALUES ($1,'heavy_rain','severe',$2,'Heavy rain expected')
       ON CONFLICT (parcel_id, event_type, forecast_date) DO NOTHING`, [parcelId, stormDay]);

    await planJobs.rescheduleForWeather({ parcelIds: [parcelId] });
    const { rows: [activity] } = await pool.query(
      'SELECT scheduled_date FROM plan_activities WHERE id = $1', [withTask.id]);
    expect(activity.scheduled_date).toBe(dayFromNow(3));
    const { rows: [task] } = await pool.query('SELECT due_at FROM tasks WHERE id = $1', [withTask.task_id]);
    expect(iso(task.due_at)).toBe(dayFromNow(3));
    await pool.query('DELETE FROM weather_alerts WHERE parcel_id = $1', [parcelId]);
  });
});

describe('a season that waited past its sowing date', () => {
  it('moves forward by the delay, keeps its spacing, and says why', async () => {
    const parcelId = await newParcel('Late plot');
    const accepted = await acceptWheat(parcelId);
    expect(accepted.planStatus).toBe('awaiting_manager');
    const before = await planRepo.activitiesForPlan(accepted.plan.id);

    // Pretend the manager arrives ten days after the planned sowing.
    const arrival = new Date(`${accepted.plan.sowing_date}T00:00:00Z`);
    arrival.setUTCDate(arrival.getUTCDate() + 10);
    await pool.query(
      `INSERT INTO parcel_managers (parcel_id, manager_id, assigned_by, permission_level, is_active)
       VALUES ($1,$2,$3,'standard',TRUE)`, [parcelId, manager.id, owner.id]);
    const started = await planService.activateAwaitingPlan(parcelId, manager.id, { today: arrival });

    expect(started.shiftedDays).toBe(10);
    expect(started.plan.sowing_date).toBe(iso(arrival));
    expect(started.plan.warnings.some((w) => /waited for a manager/.test(w))).toBe(true);
    const after = await planRepo.activitiesForPlan(accepted.plan.id);
    const shifted = (iso1, n) => {
      const d = new Date(`${iso1}T00:00:00Z`);
      d.setUTCDate(d.getUTCDate() + n);
      return iso(d);
    };
    for (const a of after) {
      const original = before.find((b) => b.id === a.id);
      expect(a.original_date).toBe(original.scheduled_date);
      if (a.status === 'pending') {
        expect(a.scheduled_date).toBe(shifted(original.scheduled_date, 10));
        expect(a.reschedule_reason).toMatch(/waited for a manager/);
      }
    }

    // A second start - two managers arriving together - does nothing.
    expect(await planService.activateAwaitingPlan(parcelId, manager.id, { today: arrival })).toBeNull();
  });

  it('can be dropped while it waits', async () => {
    const parcelId = await newParcel('Dropped plot');
    const accepted = await acceptWheat(parcelId);
    const res = await as(owner).post(`/api/v1/plans/${accepted.plan.id}/abandon`, {});
    expect(res.status).toBe(200);
    expect((await planRepo.findPlanById(accepted.plan.id)).status).toBe('abandoned');
  });
});
