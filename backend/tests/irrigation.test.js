/**
 * The irrigation plan (M1 FE-9): the water balance carried forward through the
 * forecast to the day the root zone runs short, the amount to put on, and what
 * that means for the waterings already on the calendar.
 *
 * The rules are pure and tested with plain objects; the API tests seed weather
 * rows and a season straight into the database and inject the crop and the
 * satellite pass, so nothing here touches the network.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const service = require('../src/modules/weather/weather.service');
const { irrigationPlan, amount } = require('../src/modules/weather/weather.irrigation');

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

const TODAY = '2026-03-10';
const at = (n) => service.addDays(TODAY, n);

/**
 * Wheat 60 days in (mid-season, Kc 1.15, roots 1.5 m) on sand: 80 mm/m, so
 * 0.55 × 80 × 1.5 = 66 mm the crop can use before stress. Last watered 10 days
 * ago at ET0 5 mm/day → 10 × 5.75 = 57.5 mm used by this morning.
 */
const plan = (extra = {}) => ({
  planId: 'p1', cropId: 'wheat', cropName: 'Wheat', parcelName: 'North',
  sowingDate: at(-60), harvestDate: at(90), stageBoundaries: BOUNDARIES,
  soilType: 'Sand', irrigationSource: 'canal', areaAcres: 2,
  lastIrrigationDate: at(-10), wateredToday: false, upcoming: [], irrigations: [], ...extra,
});
/** Ten recorded days and seven forecast days, each with the given figures. */
const days = (fig = {}, byDay = {}) => Array.from({ length: 17 }, (_, i) => ({
  forecastDate: at(i - 10), rainMm: 0, et0Mm: 5, ...fig, ...(byDay[i - 10] || {}),
}));
const run = (p = plan(), d = days(), scene = null) =>
  irrigationPlan({ plan: p, crop: WHEAT, days: d, scene, today: TODAY });

describe('the seven-day schedule', () => {
  it('irrigates on the day the root zone crosses what the crop can lose, and refills it', () => {
    const out = run();
    expect(out.status).toBe('ok');
    expect(out.days).toHaveLength(7);
    // 57.5 today, 63.25 tomorrow — both past 70% of 66 — then 69 ≥ 66.
    expect(out.days.map((d) => d.action).slice(0, 4)).toEqual(['watch', 'watch', 'irrigate', 'none']);
    expect(out.next).toMatchObject({ date: at(2), netMm: 69 });
    // Canal is flood watering at 60%: 69 / 0.6 = 115 mm, over 2 acres ≈ 931 m³.
    expect(out.next).toMatchObject({ grossMm: 115, grossInches: 4.5, volumeM3: 931 });
    // After the watering the count starts again from the day's own use.
    expect(out.days[3].depletionMm).toBe(6);
  });

  it('holds the watering when enough rain is forecast that day and the next', () => {
    const out = run(plan(), days({}, { 2: { rainMm: 50 } }));
    expect(out.days[2].action).toBe('hold_for_rain');
    expect(out.next).toBeNull();
  });

  it('does not hold for a shower that would barely wet the root zone', () => {
    expect(run(plan(), days({}, { 2: { rainMm: 12 } })).days[2].action).toBe('irrigate');
  });

  it('says a rainfed parcel will be short rather than telling it to irrigate', () => {
    const out = run(plan({ irrigationSource: 'rainwater' }));
    expect(out.days[2].action).toBe('short');
    expect(out.days[2].water).toBeNull();
    expect(out.next).toBeNull();
    expect(out.rainfed).toBe(true);
  });

  it('stops watering in the last two weeks before harvest', () => {
    const out = run(plan({ harvestDate: at(15) }));
    expect(out.days[2].action).toBe('none');
    expect(out.days[2].reason).toMatch(/of harvest/);
  });

  it('uses drip efficiency for a drip parcel', () => {
    expect(run(plan({ irrigationSource: 'drip' })).next.grossMm).toBe(Math.round(69 / 0.9));
  });

  it('starts from a full root zone when today’s watering is marked done', () => {
    const out = run(plan({ wateredToday: true }));
    expect(out.balance).toMatchObject({ sinceSource: 'watered_today', depletionMm: 0 });
    expect(out.days[0].depletionMm).toBe(0);
    expect(out.next).toBeNull();
  });

  it('works out a volume only when the area is known, and says so', () => {
    expect(amount(60, 'surface', 1)).toEqual({ netMm: 60, grossMm: 100, grossInches: 3.9, volumeM3: 405 });
    const out = run(plan({ areaAcres: null }));
    expect(out.next.volumeM3).toBeNull();
    expect(out.limitations.join(' ')).toMatch(/area unknown/);
  });
});

describe('the calendar against the balance', () => {
  const withIrrigation = (date, status = 'pending') => plan({
    irrigations: [{ id: 'a1', title: 'Third irrigation', status, task_id: null, scheduled_date: date }],
  });

  it('keeps a watering already on the right day', () => {
    expect(run(withIrrigation(at(2))).calendar[0]).toMatchObject({ verdict: 'keep' });
  });

  it('brings forward a watering planned after the crop runs short', () => {
    expect(run(withIrrigation(at(5))).calendar[0])
      .toMatchObject({ verdict: 'move', suggestedDate: at(2) });
  });

  it('asks about a past watering it is counting as done', () => {
    expect(run(withIrrigation(at(-1))).calendar[0].verdict).toBe('confirm');
  });

  it('lets a watering wait when the crop has water all week', () => {
    const out = run(plan({ lastIrrigationDate: at(-2), irrigations: withIrrigation(at(3)).irrigations }));
    expect(out.next).toBeNull();
    expect(out.calendar[0].verdict).toBe('later');
  });
});

describe('the satellite cross-check', () => {
  const scene = (ndmiMean, extra = {}) => ({ acquiredOn: at(-3), ndmiMean, ndviMean: 0.6, ...extra });

  it('agrees when a dry canopy meets a root zone running short', () => {
    expect(run(plan(), days(), scene(-0.1)).satellite).toMatchObject({ reading: 'dry', agrees: true });
  });

  it('flags a dry canopy the balance says is well watered', () => {
    const out = run(plan({ lastIrrigationDate: at(-2) }), days(), scene(-0.1));
    expect(out.satellite).toMatchObject({ reading: 'dry', agrees: false });
    expect(out.satellite.note).toMatch(/Walk the field/);
  });

  it('flags a moist canopy when the balance says irrigate now', () => {
    // Ten days at ET0 8: 10 × 9.2 = 92 mm, past the 66 mm the crop can lose.
    const out = run(plan(), days({ et0Mm: 8 }), scene(0.35));
    expect(out.balance.decision).toBe('irrigate');
    expect(out.satellite).toMatchObject({ reading: 'moist', agrees: false });
  });

  it('will not read moisture off bare soil or an old pass', () => {
    expect(run(plan(), days(), scene(-0.1, { ndviMean: 0.1 })).satellite.reading).toBe('bare');
    expect(run(plan(), days(), scene(-0.1, { acquiredOn: at(-20) })).satellite.reading).toBe('old');
  });
});

describe('when there is nothing to plan', () => {
  it('says why, instead of a schedule', () => {
    expect(irrigationPlan({ plan: null, crop: WHEAT, days: days(), today: TODAY }).status).toBe('no_plan');
    expect(run(plan({ sowingDate: at(5), harvestDate: at(150) })).status).toBe('not_growing');
    expect(irrigationPlan({ plan: plan(), crop: null, days: days(), today: TODAY }).status)
      .toBe('no_crop_data');
    expect(run(plan(), []).status).toBe('no_weather');
  });
});

// ---------------------------------------------------------------------------
// Over the API, against the database
// ---------------------------------------------------------------------------

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];

let owner; let manager; let stranger; let parcelId; let areaAcres;

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} irr`, `irr-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, role: u.role, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}
const as = (u) => ({
  get:  (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
});
const loaders = { cropLoader: async () => WHEAT, sceneLoader: async () => null };

/** A wheat season 60 days in, last watered 10 days ago, ET0 5 mm/day throughout. */
async function seedSeason() {
  const today = service.karachiDate(new Date());
  const day = (n) => service.addDays(today, n);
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
      `INSERT INTO weather_forecasts (parcel_id, forecast_date, min_c, max_c, rain_mm, et0_mm)
       VALUES ($1, $2, 12, 24, 0, 5)
       ON CONFLICT (parcel_id, forecast_date) DO UPDATE SET rain_mm = 0, et0_mm = 5`,
      [parcelId, day(i)]);
  }
  return { planId: p.id, day };
}

beforeAll(async () => {
  [owner, manager, stranger] = await Promise.all(['landowner', 'manager', 'landowner'].map(makeUser));
  const res = await as(owner).post('/api/v1/parcels',
    { name: 'Irrigation plot', coordinates: SQUARE, soilType: 'sandy', irrigation: 'canal' });
  parcelId = res.body.data.parcel.id;
  areaAcres = Number(res.body.data.parcel.area_acres);
  await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
});

afterAll(async () => {
  for (const u of [owner, manager, stranger]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

afterEach(async () => {
  await pool.query('DELETE FROM tasks WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM seasonal_plans WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM weather_forecasts WHERE parcel_id = $1', [parcelId]);
});

describe('GET /weather/parcels/:id/irrigation', () => {
  it('plans from the stored season, soil, water source and measured area', async () => {
    const { day } = await seedSeason();
    const out = await service.irrigationPlan(owner.id, parcelId, loaders);
    expect(out.status).toBe('ok');
    expect(out.balance).toMatchObject({ sinceSource: 'calendar_irrigation', since: day(-10) });
    expect(out.method).toBe('surface');
    expect(out.next.date).toBe(day(2));
    // The volume is from the boundary-measured area, never one a client sent.
    expect(out.next.volumeM3).toBe(Math.round((115 / 1000) * areaAcres * 4046.8564224));
  });

  it('says there is no season rather than inventing one', async () => {
    const res = await as(owner).get(`/api/v1/weather/parcels/${parcelId}/irrigation`);
    expect(res.status).toBe(200);
    expect(res.body.data.irrigation).toMatchObject({ status: 'no_plan', days: [], next: null });
  });

  it('is open to the parcel’s manager and hidden from a stranger', async () => {
    expect((await as(manager).get(`/api/v1/weather/parcels/${parcelId}/irrigation`)).status).toBe(200);
    expect((await as(stranger).get(`/api/v1/weather/parcels/${parcelId}/irrigation`)).status).toBe(404);
  });
});

describe('putting the plan’s watering on the calendar', () => {
  const tasksOn = async () => (await pool.query(
    'SELECT id, title, assigned_to, instructions, due_at FROM tasks WHERE parcel_id = $1', [parcelId])).rows;

  it('adds the watering to the season and gives the manager a task with the amount', async () => {
    const { planId, day } = await seedSeason();
    const out = await service.scheduleIrrigation(owner.id, parcelId, {}, loaders);
    expect(out).toMatchObject({ created: true, movedFrom: null });
    expect(out.activity).toMatchObject({ activity_type: 'irrigation', scheduled_date: day(2),
                                         status: 'task_created' });

    const [task] = await tasksOn();
    expect(task.assigned_to).toBe(manager.id);
    expect(task.title).toBe('Irrigate Irrigation plot — ~115 mm');
    expect(task.instructions).toMatch(/Apply about 115 mm \(4\.5 in\)/);
    const { rows } = await pool.query(
      "SELECT COUNT(*)::int AS n FROM plan_activities WHERE plan_id = $1 AND activity_type = 'irrigation'",
      [planId]);
    expect(rows[0].n).toBe(2);
  });

  it('moves the calendar’s own nearby watering instead of adding a second', async () => {
    const { planId, day } = await seedSeason();
    await pool.query(
      `INSERT INTO plan_activities (plan_id, activity_type, title, scheduled_date, original_date)
       VALUES ($1, 'irrigation', 'Third irrigation', $2, $2)`, [planId, day(5)]);

    const out = await service.scheduleIrrigation(manager.id, parcelId, {}, loaders);
    expect(out).toMatchObject({ created: true, movedFrom: day(5) });
    expect(out.activity).toMatchObject({ scheduled_date: day(2), original_date: day(5) });
    expect(out.activity.reschedule_reason).toMatch(/^Irrigation plan:/);

    // Asked again, the same watering — and its task — is found, not duplicated.
    const again = await service.scheduleIrrigation(manager.id, parcelId, {}, loaders);
    expect(again).toMatchObject({ created: false, taskId: out.taskId });
    expect(await tasksOn()).toHaveLength(1);
  });

  it('refuses a day the plan did not choose', async () => {
    const { day } = await seedSeason();
    await expect(service.scheduleIrrigation(owner.id, parcelId, { date: day(4) }, loaders))
      .rejects.toMatchObject({ statusCode: 422, errors: [{ field: 'date' }] });
  });

  it('turns away a stranger, and says why when the crop figures cannot be read', async () => {
    await seedSeason();
    const path = `/api/v1/weather/parcels/${parcelId}/irrigation/schedule`;
    expect((await as(stranger).post(path, {})).status).toBe(404);
    // Over HTTP the crop comes from the agro service, which this suite does not run.
    const res = await as(owner).post(path, {});
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('parcelId');
    expect(await tasksOn()).toHaveLength(0);
  });

  it('rejects a date that is not a date', async () => {
    const res = await as(owner).post(`/api/v1/weather/parcels/${parcelId}/irrigation/schedule`,
      { date: 'tomorrow' });
    expect(res.status).toBe(422);
  });
});
