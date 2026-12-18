/**
 * Seasonal plans and the crop calendar.
 *
 * Two halves. The generator is pure date arithmetic and is tested on its own —
 * sowing windows that cross the new year, stage boundaries, irrigation spacing.
 * The rest goes through the API against a plan seeded directly, because the agro
 * service is not running in tests and a plan is a plan however it was created.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const { generatePlan, sowingWindow, chooseSowingDate } = require('../src/modules/plans/plan.generator');
const planRepo = require('../src/modules/plans/plan.repository');
const planJobs = require('../src/jobs/plan.jobs');

let owner; let manager; let stranger;
let parcelId;

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];

// Wheat: sown mid-November to mid-December, harvested in April. A Rabi crop, so
// its sowing window crosses the new year — the case most likely to be got wrong.
const WHEAT_CALENDAR = {
  sowing_start_month: 11, sowing_start_fortnight: 1,
  sowing_end_month: 12, sowing_end_fortnight: 2,
  harvest_start_month: 4, harvest_start_fortnight: 1,
  harvest_end_month: 5, harvest_end_fortnight: 1,
  sowing_label: '1–30 November', harvest_label: 'April',
};

const WHEAT_RECOMMENDATION = {
  crop_id: 'wheat', crop_name: 'Wheat', season: 'rabi',
  total_growing_period_days: { min: 120, typical: 150, max: 160 },
  water_requirement_mm: { min: 450, max: 650 },
  calendar: WHEAT_CALENDAR,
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
    [`${role} p`, `plan-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, role: u.role, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:   (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post:  (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  patch: (p, b) => request(app).patch(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

const iso = (d) => d.toISOString().slice(0, 10);
const dayFromNow = (n) => {
  const d = new Date();
  d.setUTCDate(d.getUTCDate() + n);
  return iso(d);
};

/** Seed a plan the way accepting a recommendation would, without the agro call. */
async function seedPlan({ today = new Date(), areaAcres = 12.5 } = {}) {
  const generated = generatePlan(WHEAT_RECOMMENDATION, WHEAT_CROP, { areaAcres, today });
  const plan = await planRepo.createPlan({
    parcelId, recommendationId: null, cropId: 'wheat', cropName: 'Wheat', season: 'rabi',
    sowingDate: generated.sowingDate, harvestDate: generated.harvestDate,
    areaAcres, generatedFrom: generated.generatedFrom, warnings: generated.warnings,
    createdBy: owner.id,
  }, generated.activities);
  return { plan, generated };
}

beforeAll(async () => {
  await pool.query('SELECT postgis_version()');
  owner = await makeUser('landowner');
  stranger = await makeUser('landowner');
  manager = await makeUser('manager');

  const p = await as(owner).post('/api/v1/parcels', { name: 'Plan plot', coordinates: SQUARE });
  parcelId = p.body.data.parcel.id;
  await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
});

afterAll(async () => {
  for (const u of [owner, stranger, manager]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

beforeEach(async () => {
  await pool.query('DELETE FROM seasonal_plans WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM weather_alerts WHERE parcel_id = $1', [parcelId]);
});

describe('the generator — sowing windows', () => {
  it('sows on the day the window opens when it is still ahead', () => {
    // 1 October: November's window has not opened yet.
    const { sowingDate, warnings } = chooseSowingDate(
      WHEAT_CALENDAR, new Date(Date.UTC(2026, 9, 1)));
    expect(sowingDate.toISOString().slice(0, 10)).toBe('2026-11-01');
    expect(warnings).toHaveLength(0);
  });

  it('sows today when today is inside the window', () => {
    const today = new Date(Date.UTC(2026, 10, 20)); // 20 November
    const { sowingDate, warnings } = chooseSowingDate(WHEAT_CALENDAR, today);
    expect(sowingDate.toISOString().slice(0, 10)).toBe('2026-11-20');
    expect(warnings).toHaveLength(0);
  });

  it('handles a window that runs into the new year', () => {
    // A November-to-January window is still open on 5 January, and it belongs to
    // the season that started the previous November — not to next November's.
    const januaryCalendar = { ...WHEAT_CALENDAR, sowing_end_month: 1, sowing_end_fortnight: 2 };
    const window = sowingWindow(januaryCalendar, new Date(Date.UTC(2027, 0, 5)));
    expect(window.start.toISOString().slice(0, 10)).toBe('2026-11-01');
    expect(window.end.toISOString().slice(0, 10)).toBe('2027-01-31');
  });

  it('warns rather than silently planning eleven months out', () => {
    // 20 December is past a window that closed on the 15th.
    const late = { ...WHEAT_CALENDAR, sowing_end_month: 12, sowing_end_fortnight: 1 };
    const { sowingDate, warnings } = chooseSowingDate(late, new Date(Date.UTC(2026, 11, 20)));

    expect(sowingDate.toISOString().slice(0, 10)).toBe('2027-11-01');
    expect(warnings[0].code).toBe('WINDOW_PASSED');
    expect(warnings[0].message).toMatch(/closed for this season/i);
  });

  it('starts from today, and says so, when there is no calendar at all', () => {
    const { sowingDate, warnings } = chooseSowingDate(null, new Date(Date.UTC(2026, 5, 10)));
    expect(sowingDate.toISOString().slice(0, 10)).toBe('2026-06-10');
    expect(warnings[0].code).toBe('NO_CALENDAR');
  });

  it('respects the second fortnight', () => {
    const midMonth = { ...WHEAT_CALENDAR, sowing_start_fortnight: 2 };
    const { sowingDate } = chooseSowingDate(midMonth, new Date(Date.UTC(2026, 9, 1)));
    expect(sowingDate.toISOString().slice(0, 10)).toBe('2026-11-16');
  });
});

describe('the generator — the season it lays out', () => {
  const plan = () => generatePlan(WHEAT_RECOMMENDATION, WHEAT_CROP,
    { areaAcres: 12.5, today: new Date(Date.UTC(2026, 10, 1)) });

  it('runs from sowing to harvest across the crop’s stage lengths', () => {
    const p = plan();
    // 20 + 30 + 60 + 40 = 150 days.
    expect(p.sowingDate).toBe('2026-11-01');
    expect(p.totalDays).toBe(150);
    expect(p.harvestDate).toBe('2027-03-31');
  });

  it('opens with sowing and closes with harvest', () => {
    const { activities } = plan();
    expect(activities[0].activityType).toBe('sowing');
    expect(activities[activities.length - 1].activityType).toBe('harvest');
    expect(activities[activities.length - 1].scheduledDate).toBe('2027-03-31');
  });

  it('spaces irrigations from the water requirement, and stops before harvest', () => {
    const { activities, generatedFrom } = plan();
    const irrigations = activities.filter((a) => a.activityType === 'irrigation');

    // 550 mm typical / 75 mm ≈ 7 cycles, plus the watering-in after sowing.
    expect(generatedFrom.irrigations).toBe(7);
    expect(irrigations).toHaveLength(8);

    // The field has to dry out before harvest.
    const last = irrigations[irrigations.length - 1];
    expect(last.dayOffset).toBeLessThanOrEqual(150 - 14);
  });

  it('puts fertiliser at sowing and at the first two stage changes', () => {
    const fert = plan().activities.filter((a) => a.activityType === 'fertilisation');
    expect(fert).toHaveLength(3);
    expect(fert.map((f) => f.dayOffset)).toEqual([0, 20, 50]);
    expect(fert[1].stage).toBe('development');
    expect(fert[2].stage).toBe('mid_season');
  });

  it('tags every activity with the stage it falls in', () => {
    for (const a of plan().activities) {
      expect(['initial', 'development', 'mid_season', 'late_season']).toContain(a.stage);
    }
  });

  it('keeps activities in date order', () => {
    const dates = plan().activities.map((a) => a.scheduledDate);
    expect([...dates].sort()).toEqual(dates);
  });

  it('scales the wording to the parcel, and records what it was built from', () => {
    const p = plan();
    expect(p.activities[0].details).toMatch(/12\.5 acres/);
    expect(p.generatedFrom.areaAcres).toBe(12.5);
    expect(p.generatedFrom.stageBoundaries).toHaveLength(4);
  });

  it('estimates stages rather than refusing when the crop has none', () => {
    const p = generatePlan(WHEAT_RECOMMENDATION, {}, { today: new Date(Date.UTC(2026, 10, 1)) });
    // A plan with approximate stages beats no plan, as long as it says so.
    expect(p.warnings.some((w) => w.code === 'ESTIMATED_STAGES')).toBe(true);
    expect(p.activities.length).toBeGreaterThan(5);
  });
});

describe('the generator — the calendar as the agro service sends it', () => {
  // The recommendation snapshot holds the calendar nested, not flat. Reading only
  // the flat form put NO_CALENDAR on every real plan and started it from today.
  const NESTED = {
    crop_id: 'wheat', province: 'Punjab', season: 'rabi',
    sowing: { start: { month: 11, fortnight: 1 }, end: { month: 12, fortnight: 2 },
              label: '1–30 November' },
    harvest: { start: { month: 4, fortnight: 1 }, end: { month: 5, fortnight: 1 }, label: 'April' },
  };

  it('reads the nested calendar and waits for the sowing window', () => {
    const p = generatePlan({ ...WHEAT_RECOMMENDATION, calendar: NESTED }, WHEAT_CROP,
      { today: new Date(Date.UTC(2026, 8, 10)) });
    expect(p.warnings.map((w) => w.code)).not.toContain('NO_CALENDAR');
    expect(p.sowingDate).toBe('2026-11-01');
    expect(p.activities[0].details).toMatch(/1–30 November/);
  });
});

describe('the generator — following a crop guide', () => {
  // A cut-down template in the agro service's shape (GET /crops/:id/activities).
  const GUIDE = {
    id: 'wheat-punjab-irrigated', crop_id: 'wheat', province: 'Punjab', water_regime: 'irrigated',
    title: 'Irrigated wheat - Punjab', reference_season_days: 150,
    source: 'Punjab Agriculture Department', confidence: 'medium',
    activities: [
      { activity_type: 'sowing', day: 0, anchor: 'sowing', stage: 'initial',
        title: 'Sow wheat (40 kg seed per acre)', details: 'Treat the seed first.',
        source: 'Department plan', confidence: 'high' },
      { activity_type: 'irrigation', day: 22, anchor: 'sowing', stage: 'initial',
        title: '1st irrigation - crown-root stage', details: '20-25 days after sowing.',
        source: 'Department advisory', confidence: 'high' },
      { activity_type: 'fertilisation', day: 22, anchor: 'sowing', stage: 'initial',
        title: 'Second half of the urea, with the 1st irrigation', details: 'Broadcast on moist soil.',
        source: 'Dawn (2004)', confidence: 'medium' },
      { activity_type: 'pest_control', day: 75, anchor: 'season', stage: 'mid_season',
        title: 'Check for yellow rust and aphids', details: 'Walk the field.',
        source: 'General extension practice', confidence: 'low' },
      { activity_type: 'irrigation', day: 90, anchor: 'season', stage: 'mid_season',
        title: '3rd irrigation - boot stage', details: 'Ear swelling.',
        source: 'Dawn (2006)', confidence: 'medium' },
      { activity_type: 'harvest', day: 150, anchor: 'season', stage: 'late_season',
        title: 'Harvest wheat', details: 'Grain moisture about 16-17%.',
        source: 'Dawn (2004)', confidence: 'medium' },
    ],
  };
  const today = new Date(Date.UTC(2026, 10, 1));

  it('lays out the guide’s own steps instead of the generic pattern', () => {
    const p = generatePlan(WHEAT_RECOMMENDATION, WHEAT_CROP, { template: GUIDE, today, areaAcres: 10 });
    expect(p.activities.map((a) => a.title)).toEqual(GUIDE.activities.map((a) => a.title));
    expect(p.activities.some((a) => a.title === 'Watering-in after sowing')).toBe(false);
    expect(p.generatedFrom.schedule).toBe('crop_guide');
    expect(p.generatedFrom.template).toMatchObject({ id: 'wheat-punjab-irrigated' });
    expect(p.generatedFrom.irrigations).toBe(2);
  });

  it('keeps urea after the irrigation it goes with on the same day', () => {
    const day22 = generatePlan(WHEAT_RECOMMENDATION, WHEAT_CROP, { template: GUIDE, today })
      .activities.filter((a) => a.dayOffset === 22).map((a) => a.activityType);
    expect(day22).toEqual(['irrigation', 'fertilisation']);
  });

  it('fixes sowing-anchored days and scales season-anchored ones with the season', () => {
    // A 120-day season: crown root stays at day 22, the boot irrigation moves to 72.
    const short = { ...WHEAT_CROP, stage_days: {
      initial: { typical: 16 }, development: { typical: 24 },
      mid_season: { typical: 48 }, late_season: { typical: 32 } } };
    const p = generatePlan(WHEAT_RECOMMENDATION, short, { template: GUIDE, today });
    const day = (title) => p.activities.find((a) => a.title.startsWith(title)).dayOffset;
    expect(p.totalDays).toBe(120);
    expect(day('1st irrigation')).toBe(22);
    expect(day('3rd irrigation')).toBe(72);
    expect(day('Harvest')).toBe(120);
  });

  it('names the source of every step and flags general advice', () => {
    const p = generatePlan(WHEAT_RECOMMENDATION, WHEAT_CROP, { template: GUIDE, today });
    expect(p.activities.every((a) => /Source: /.test(a.details))).toBe(true);
    const rust = p.activities.find((a) => a.title.startsWith('Check for yellow rust'));
    expect(rust.details).toMatch(/^General advice, not from the department guide\./);
  });

  it('says so on every step when the guide is lent from another province', () => {
    const lent = { ...GUIDE, fallback_for: 'Sindh' };
    const p = generatePlan(WHEAT_RECOMMENDATION, WHEAT_CROP, { template: lent, today });
    expect(p.generatedFrom.schedule).toBe('crop_guide');
    expect(p.generatedFrom.template).toMatchObject({ basedOnProvince: 'Punjab' });
    expect(p.activities.every((a) => a.details.startsWith('Based on Punjab guidance. '))).toBe(true);
    expect(p.warnings.map((w) => w.code)).toContain('GUIDE_FROM_OTHER_PROVINCE');
    // A province's own guide carries neither.
    const own = generatePlan(WHEAT_RECOMMENDATION, WHEAT_CROP, { template: GUIDE, today });
    expect(own.generatedFrom.template.basedOnProvince).toBeNull();
    expect(own.warnings.map((w) => w.code)).not.toContain('GUIDE_FROM_OTHER_PROVINCE');
  });

  it('ignores a template with no steps and keeps the generic schedule', () => {
    for (const template of [null, WHEAT_CROP, { ...GUIDE, activities: [] }]) {
      const p = generatePlan(WHEAT_RECOMMENDATION, WHEAT_CROP, { template, today });
      expect(p.generatedFrom.schedule).toBe('generic');
      expect(p.activities.some((a) => a.title === 'Watering-in after sowing')).toBe(true);
    }
  });
});

describe('plans over the API', () => {
  it('returns the plan with its activities', async () => {
    const { plan } = await seedPlan();

    const res = await as(owner).get(`/api/v1/plans/${plan.id}`);
    expect(res.status).toBe(200);
    expect(res.body.data.plan.crop_name).toBe('Wheat');
    expect(res.body.data.activities.length).toBeGreaterThan(10);
    expect(res.body.data.activities[0].activity_type).toBe('sowing');
    // original_date starts equal to scheduled_date, so a later move is visible.
    expect(res.body.data.activities[0].original_date)
      .toBe(res.body.data.activities[0].scheduled_date);

    // A DATE is a calendar date, not a moment. Serialised as a timestamp it
    // arrives a day early for every client east of UTC — see the type parser in
    // config/database.js.
    expect(res.body.data.plan.sowing_date).toMatch(/^\d{4}-\d{2}-\d{2}$/);
    expect(res.body.data.activities[0].scheduled_date).toMatch(/^\d{4}-\d{2}-\d{2}$/);
  });

  it('allows only one live season per parcel', async () => {
    await seedPlan();
    const second = await seedPlan();
    // The partial unique index decides this, not a read-then-write.
    expect(second.plan).toBeNull();
  });

  it('frees the parcel once the season is closed', async () => {
    const { plan } = await seedPlan();
    await as(owner).post(`/api/v1/plans/${plan.id}/complete`, {});
    const next = await seedPlan();
    expect(next.plan).not.toBeNull();
  });

  it('will not let a manager end a season', async () => {
    const { plan } = await seedPlan();
    expect((await as(manager).post(`/api/v1/plans/${plan.id}/abandon`, {})).status).toBe(403);
    expect((await as(owner).post(`/api/v1/plans/${plan.id}/abandon`, {})).status).toBe(200);
  });

  it('shows the calendar to an assigned manager and nothing to a stranger', async () => {
    await seedPlan();
    expect((await as(manager).get(`/api/v1/plans/calendar?parcelId=${parcelId}`))
      .body.data.activities.length).toBeGreaterThan(0);

    expect((await as(stranger).get('/api/v1/plans/calendar')).body.data.activities).toHaveLength(0);
    expect((await as(stranger).get(`/api/v1/plans/calendar?parcelId=${parcelId}`)).status).toBe(404);
  });

  it('filters the calendar to a date range', async () => {
    const { plan, generated } = await seedPlan();
    const res = await as(owner).get(
      `/api/v1/plans/calendar?parcelId=${parcelId}&from=${generated.sowingDate}&to=${generated.sowingDate}`);
    // Sowing day only: sow, basal fertiliser.
    expect(res.body.data.activities.every((a) => a.scheduled_date === generated.sowingDate))
      .toBe(true);
    expect(res.body.data.activities.length).toBeGreaterThanOrEqual(2);
    expect(res.body.data.activities[0].plan_id).toBe(plan.id);
  });
});

describe('moving an activity', () => {
  it('keeps the original date and demands a reason', async () => {
    const { plan } = await seedPlan();
    const activities = await planRepo.activitiesForPlan(plan.id);
    const target = activities.find((a) => a.activity_type === 'irrigation');
    const originalDate = target.scheduled_date;

    const noReason = await as(manager).patch(`/api/v1/plans/activities/${target.id}`,
      { scheduledDate: dayFromNow(40) });
    expect(noReason.status).toBe(422);

    const moved = await as(manager).patch(`/api/v1/plans/activities/${target.id}`,
      { scheduledDate: dayFromNow(40), reason: 'Canal closure that week' });

    expect(moved.status).toBe(200);
    expect(moved.body.data.activity.scheduled_date).toBe(dayFromNow(40));
    // The difference between plan and reality must stay visible.
    expect(moved.body.data.activity.original_date).toBe(originalDate);
    expect(moved.body.data.activity.reschedule_reason).toMatch(/Canal closure/);
  });

  it('marks an activity done', async () => {
    const { plan } = await seedPlan();
    const [first] = await planRepo.activitiesForPlan(plan.id);
    const res = await as(manager).patch(`/api/v1/plans/activities/${first.id}/status`,
      { status: 'done' });
    expect(res.status).toBe(200);
    expect(res.body.data.activity.status).toBe('done');
  });

  it('hides an activity from a stranger', async () => {
    const { plan } = await seedPlan();
    const [first] = await planRepo.activitiesForPlan(plan.id);
    expect((await as(stranger).patch(`/api/v1/plans/activities/${first.id}`,
      { scheduledDate: dayFromNow(5), reason: 'because' })).status).toBe(404);
  });
});

describe('turning an activity into work (FR5.5)', () => {
  it('creates a task through the tasks module, assigned to the manager', async () => {
    const { plan } = await seedPlan();
    const [first] = await planRepo.activitiesForPlan(plan.id);

    const res = await as(owner).post(`/api/v1/plans/activities/${first.id}/task`, {});
    expect(res.status).toBe(201);
    expect(res.body.data.task.source).toBe('calendar');
    expect(res.body.data.task.assigned_to).toBe(manager.id);
    expect(res.body.data.activity.status).toBe('task_created');
    expect(res.body.data.activity.task_id).toBe(res.body.data.task.id);

    // It behaves like any other task: the lifecycle log opens with its creation.
    const task = await as(owner).get(`/api/v1/tasks/${res.body.data.task.id}`);
    expect(task.body.data.task.events[0].action).toBe('created');
  });

  it('refuses to create a second task for the same activity', async () => {
    const { plan } = await seedPlan();
    const [first] = await planRepo.activitiesForPlan(plan.id);

    await as(owner).post(`/api/v1/plans/activities/${first.id}/task`, {});
    const again = await as(owner).post(`/api/v1/plans/activities/${first.id}/task`, {});
    expect(again.status).toBe(422);
  });
});

describe('changing the crop before sowing', () => {
  async function sowingOf(plan) {
    return (await planRepo.activitiesForPlan(plan.id)).find((a) => a.activity_type === 'sowing');
  }

  it('withdraws an unsown plan, cancels its tasks and frees the parcel', async () => {
    const { plan } = await seedPlan();
    await pool.query("UPDATE parcels SET active_crop = 'Wheat' WHERE id = $1", [parcelId]);
    const sowing = await sowingOf(plan);
    const made = await as(owner).post(`/api/v1/plans/activities/${sowing.id}/task`, {});
    const taskId = made.body.data.task.id;

    const res = await as(owner).post(`/api/v1/plans/${plan.id}/replan`, {});
    expect(res.status).toBe(200);
    expect(res.body.data.cancelledTasks).toBe(1);

    const closed = await planRepo.findPlanById(plan.id);
    expect(closed.status).toBe('abandoned');
    // Recorded as a change of crop, not a failed season.
    expect(closed.close_reason).toMatch(/before sowing/);

    // Cancelled, not deleted: the task and its history stay on the record.
    const task = await as(owner).get(`/api/v1/tasks/${taskId}`);
    expect(task.body.data.task.status).toBe('cancelled');
    expect(task.body.data.task.events.at(-1).to_status).toBe('cancelled');

    const { rows } = await pool.query('SELECT active_crop FROM parcels WHERE id = $1', [parcelId]);
    expect(rows[0].active_crop).toBeNull();
    expect((await seedPlan()).plan).not.toBeNull();
  });

  it('refuses once the sowing is marked done', async () => {
    const { plan } = await seedPlan();
    await as(owner).patch(`/api/v1/plans/activities/${(await sowingOf(plan)).id}/status`,
                          { status: 'done' });

    const listed = await as(owner).get(`/api/v1/plans?parcelId=${parcelId}&status=active`);
    expect(listed.body.data.plans[0].season_started).toBe(true);

    const res = await as(owner).post(`/api/v1/plans/${plan.id}/replan`, {});
    expect(res.status).toBe(409);
    expect(res.body.errors[0].field).toBe('plan');
    expect((await planRepo.findPlanById(plan.id)).status).toBe('active');
  });

  it('refuses once the manager has started the sowing task, though the activity is not done', async () => {
    // Finishing a task does not mark its activity done, so the activity alone
    // would say "not started" for a field that is being sown.
    const { plan } = await seedPlan();
    const made = await as(owner).post(
      `/api/v1/plans/activities/${(await sowingOf(plan)).id}/task`, {});
    await as(manager).patch(`/api/v1/tasks/${made.body.data.task.id}/status`,
                            { status: 'in_progress' });

    expect((await as(owner).post(`/api/v1/plans/${plan.id}/replan`, {})).status).toBe(409);
  });

  it('leaves it to the landowner', async () => {
    const { plan } = await seedPlan();
    expect((await as(manager).post(`/api/v1/plans/${plan.id}/replan`, {})).status).toBe(403);
    expect((await as(stranger).post(`/api/v1/plans/${plan.id}/replan`, {})).status).toBe(404);
  });

  it('lists a season still waiting for its manager', async () => {
    const generated = generatePlan(WHEAT_RECOMMENDATION, WHEAT_CROP, { areaAcres: 12.5 });
    await planRepo.createPlan({
      status: 'awaiting_manager', parcelId, cropId: 'wheat', cropName: 'Wheat', season: 'rabi',
      sowingDate: generated.sowingDate, harvestDate: generated.harvestDate, areaAcres: 12.5,
      generatedFrom: generated.generatedFrom, warnings: generated.warnings, createdBy: owner.id,
    }, generated.activities);

    const res = await as(owner).get(`/api/v1/plans?parcelId=${parcelId}&status=awaiting_manager`);
    expect(res.status).toBe(200);
    expect(res.body.data.plans).toHaveLength(1);
    expect(res.body.data.plans[0].season_started).toBe(false);
  });
});

describe('the suggestion job', () => {
  it('nudges once about an activity falling due, not every run', async () => {
    const { plan } = await seedPlan();
    // Pull one activity into the next two days.
    const [first] = await planRepo.activitiesForPlan(plan.id);
    await pool.query('UPDATE plan_activities SET scheduled_date = $2 WHERE id = $1',
                     [first.id, dayFromNow(2)]);

    const run = await planJobs.suggestUpcomingActivities();
    expect(run.ids).toContain(first.id);

    for (const u of [owner, manager]) {
      const feed = await as(u).get('/api/v1/notifications?unreadOnly=true');
      expect(feed.body.data.notifications.some((n) => n.type === 'calendar_activity_due'))
        .toBe(true);
    }

    // A daily run must not nag about the same irrigation three mornings running.
    expect((await planJobs.suggestUpcomingActivities()).ids).not.toContain(first.id);
  });

  it('leaves something a fortnight out alone', async () => {
    const { plan } = await seedPlan();
    const [first] = await planRepo.activitiesForPlan(plan.id);
    await pool.query('UPDATE plan_activities SET scheduled_date = $2 WHERE id = $1',
                     [first.id, dayFromNow(14)]);
    expect((await planJobs.suggestUpcomingActivities()).ids).not.toContain(first.id);
  });
});

describe('weather rescheduling (FR8.5 / ER30)', () => {
  /** Raise an alert on this parcel for a given day. */
  async function raiseAlert(forecastDate, eventType = 'heavy_rain') {
    await pool.query(
      `INSERT INTO weather_alerts (parcel_id, event_type, severity, forecast_date, headline)
       VALUES ($1,$2,'severe',$3,$4)
       ON CONFLICT (parcel_id, event_type, forecast_date) DO NOTHING`,
      [parcelId, eventType, forecastDate, `Heavy rain expected — 60 mm`]);
  }

  it('moves a spraying job out of a storm and tells both parties', async () => {
    const { plan } = await seedPlan();
    const activities = await planRepo.activitiesForPlan(plan.id);
    const target = activities.find((a) => a.activity_type === 'fertilisation');

    const stormDay = dayFromNow(1);
    // The generated calendar can put another rain-sensitive job (irrigation) on
    // that day too, depending on today's date. Clear the day so only the target is there.
    await pool.query(
      'UPDATE plan_activities SET scheduled_date = $3 WHERE plan_id = $1 AND scheduled_date = $2 AND id <> $4',
      [plan.id, stormDay, dayFromNow(40), target.id]);
    await pool.query('UPDATE plan_activities SET scheduled_date = $2 WHERE id = $1',
                     [target.id, stormDay]);
    await raiseAlert(stormDay);

    const run = await planJobs.rescheduleForWeather({ parcelIds: [parcelId] });
    expect(run.moved).toBe(1);
    expect(run.changes[0].activityId).toBe(target.id);
    expect(run.changes[0].from).toBe(stormDay);
    expect(run.changes[0].to).toBe(dayFromNow(2));

    const { rows } = await pool.query(
      'SELECT scheduled_date, original_date, reschedule_reason FROM plan_activities WHERE id = $1',
      [target.id]);
    expect(rows[0].scheduled_date).toBe(dayFromNow(2));
    // The original is untouched, so the move reads as a change rather than as
    // the plan always having said that.
    expect(rows[0].original_date).not.toBe(dayFromNow(2));
    expect(rows[0].reschedule_reason).toMatch(/Heavy rain/);

    const feed = await as(manager).get('/api/v1/notifications?unreadOnly=true');
    expect(feed.body.data.notifications.some((n) => n.type === 'calendar_rescheduled')).toBe(true);
  });

  it('does not walk the same activity down the calendar on every run', async () => {
    const { plan } = await seedPlan();
    const target = (await planRepo.activitiesForPlan(plan.id))
      .find((a) => a.activity_type === 'fertilisation');
    const stormDay = dayFromNow(1);
    await pool.query('UPDATE plan_activities SET scheduled_date = $2 WHERE id = $1',
                     [target.id, stormDay]);
    await raiseAlert(stormDay);

    await planJobs.rescheduleForWeather({ parcelIds: [parcelId] });
    const after = await planJobs.rescheduleForWeather({ parcelIds: [parcelId] });
    expect(after.moved).toBe(0);
  });

  it('leaves activities the weather does not spoil where they are', async () => {
    const { plan } = await seedPlan();
    const target = (await planRepo.activitiesForPlan(plan.id))
      .find((a) => a.activity_type === 'weeding');
    const windyDay = dayFromNow(1);
    await pool.query('UPDATE plan_activities SET scheduled_date = $2 WHERE id = $1',
                     [target.id, windyDay]);
    // Wind ruins spraying, not weeding. A calendar that reshuffles for every
    // forecast stops being trusted.
    await raiseAlert(windyDay, 'high_wind');

    expect((await planJobs.rescheduleForWeather({ parcelIds: [parcelId] })).moved).toBe(0);
  });

  it('leaves it put when every nearby day is just as bad', async () => {
    const { plan } = await seedPlan();
    const target = (await planRepo.activitiesForPlan(plan.id))
      .find((a) => a.activity_type === 'fertilisation');
    await pool.query('UPDATE plan_activities SET scheduled_date = $2 WHERE id = $1',
                     [target.id, dayFromNow(1)]);
    for (let i = 1; i <= 6; i += 1) await raiseAlert(dayFromNow(i));

    // Moving it somewhere equally bad would be movement, not a decision.
    expect((await planJobs.rescheduleForWeather({ parcelIds: [parcelId] })).moved).toBe(0);
  });
});
