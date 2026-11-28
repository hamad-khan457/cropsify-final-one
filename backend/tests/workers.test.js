/**
 * Workers, GPS attendance and wages.
 *
 * The geofence is the point: a worker's presence is a coordinate measured against
 * the parcel polygon from migration 010, not a manager's word for it. Outside the
 * fence the check-in is still recorded and flagged — a refused check-in leaves no
 * evidence, while a flagged one leaves the manager something to review (ER20).
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const service = require('../src/modules/workers/worker.service');
const workerJobs = require('../src/jobs/worker.jobs');

let owner; let manager; let stranger; let workerUser; let otherWorkerUser;
let parcelId; let noBoundaryParcelId;

// About 220 m on a side, centred on 33.6 N / 73.0 E near Rawalpindi.
const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];
const INSIDE = { lat: 33.6000, lng: 73.0000 };
const JUST_OUTSIDE = { lat: 33.6005, lng: 73.0015 };  // ~50 m out: inside tolerance
const FAR_AWAY = { lat: 33.7000, lng: 73.1000 };      // ~13 km out

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} w`, `wrk-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, role: u.role, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:   (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post:  (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  patch: (p, b) => request(app).patch(p).set('Authorization', `Bearer ${u.token}`).send(b),
  put:   (p, b) => request(app).put(p).set('Authorization', `Bearer ${u.token}`).send(b),
  del:   (p) => request(app).delete(p).set('Authorization', `Bearer ${u.token}`),
});

const registerWorker = (body = {}, user = manager) =>
  as(user).post('/api/v1/workers', {
    parcelId, fullName: 'Abdul Rehman', phone: '03001234567',
    skill: 'General field worker', dailyWagePkr: 900, ...body,
  });

beforeAll(async () => {
  await pool.query('SELECT postgis_version()');
  owner = await makeUser('landowner');
  stranger = await makeUser('landowner');
  manager = await makeUser('manager');
  workerUser = await makeUser('worker');
  otherWorkerUser = await makeUser('worker');

  const p = await as(owner).post('/api/v1/parcels', { name: 'Worker plot', coordinates: SQUARE });
  parcelId = p.body.data.parcel.id;

  // A parcel with no boundary drawn, to prove "could not check" is not "failed".
  const np = await as(owner).post('/api/v1/parcels', { name: 'Unmapped plot' });
  noBoundaryParcelId = np.body.data.parcel.id;

  await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
  await as(owner).post('/api/v1/managers/assignments',
    { parcelId: noBoundaryParcelId, managerId: manager.id });
});

afterAll(async () => {
  for (const u of [owner, stranger, manager, workerUser, otherWorkerUser]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

beforeEach(async () => {
  await pool.query('DELETE FROM workers WHERE parcel_id = ANY($1)',
                   [[parcelId, noBoundaryParcelId]]);
});

describe('registering workers', () => {
  it('records the employment details', async () => {
    const res = await registerWorker();
    expect(res.status).toBe(201);
    expect(res.body.data.worker.full_name).toBe('Abdul Rehman');
    expect(Number(res.body.data.worker.daily_wage_pkr)).toBe(900);
    // Sensible defaults rather than nulls the wage maths would trip over.
    expect(res.body.data.worker.late_deduction_pct).toBe(25);
    expect(res.body.data.worker.shift_start).toMatch(/^08:00/);
  });

  it('links a login only if it is actually a worker account', async () => {
    const good = await registerWorker({ userId: workerUser.id });
    expect(good.status).toBe(201);
    expect(good.body.data.worker.user_id).toBe(workerUser.id);

    const bad = await registerWorker({ userId: manager.id, fullName: 'Not a worker' });
    expect(bad.status).toBe(422);
    expect(bad.body.errors.find((e) => e.field === 'userId')).toBeDefined();
  });

  it('links the worker’s own login by phone, so their app has a record to use', async () => {
    const phone = `031${String(Date.now()).slice(-8)}`;
    await pool.query('UPDATE users SET phone = $1 WHERE id = $2', [phone, workerUser.id]);
    try {
      const res = await registerWorker({ phone });
      expect(res.status).toBe(201);
      expect(res.body.data.worker.user_id).toBe(workerUser.id);
    } finally {
      await pool.query('UPDATE users SET phone = NULL WHERE id = $1', [workerUser.id]);
    }
  });

  it('never links a non-worker account by phone', async () => {
    const phone = `032${String(Date.now()).slice(-8)}`;
    await pool.query('UPDATE users SET phone = $1 WHERE id = $2', [phone, manager.id]);
    try {
      const res = await registerWorker({ phone });
      expect(res.status).toBe(201);
      expect(res.body.data.worker.user_id).toBeNull();
    } finally {
      await pool.query('UPDATE users SET phone = NULL WHERE id = $1', [manager.id]);
    }
  });

  it('needs a positive wage', async () => {
    const res = await registerWorker({ dailyWagePkr: 0 });
    expect(res.status).toBe(422);
    expect(res.body.errors.find((e) => e.field === 'dailyWagePkr')).toBeDefined();
  });

  it('hides the parcel from a stranger', async () => {
    expect((await registerWorker({}, stranger)).status).toBe(404);
  });
});

describe('a worker seeing themselves', () => {
  it('lists only their own record, with today’s status', async () => {
    await registerWorker({ userId: workerUser.id });
    await registerWorker({ fullName: 'Co-worker', dailyWagePkr: 1200 });
    await as(workerUser).post('/api/v1/workers/attendance/check-in', INSIDE);

    const res = await as(workerUser).get('/api/v1/workers');
    expect(res.status).toBe(200);
    expect(res.body.data.workers).toHaveLength(1);
    expect(res.body.data.workers[0].user_id).toBe(workerUser.id);
    expect(res.body.data.workers[0].today_status).not.toBeNull();
  });

  it('gives a worker with no record an empty list, not an error', async () => {
    const res = await as(otherWorkerUser).get('/api/v1/workers');
    expect(res.status).toBe(200);
    expect(res.body.data.workers).toEqual([]);
  });

  it('lets a worker read their own month of attendance, and no one else’s', async () => {
    const mine = (await registerWorker({ userId: workerUser.id })).body.data.worker.id;
    await as(workerUser).post('/api/v1/workers/attendance/check-in', INSIDE);

    const own = await as(workerUser).get(`/api/v1/workers/${mine}/attendance`);
    expect(own.status).toBe(200);
    expect(own.body.data.attendance.length).toBeGreaterThan(0);

    expect((await as(otherWorkerUser).get(`/api/v1/workers/${mine}/attendance`)).status).toBe(404);
  });
});

describe('GPS check-in', () => {
  beforeEach(async () => {
    await registerWorker({ userId: workerUser.id });
  });

  it('accepts a check-in inside the boundary and stamps the server clock', async () => {
    const before = Date.now();
    const res = await as(workerUser).post('/api/v1/workers/attendance/check-in', INSIDE);

    expect(res.status).toBe(201);
    expect(res.body.data.attendance.is_within_geofence).toBe(true);
    expect(Number(res.body.data.attendance.distance_m)).toBe(0);
    // FR1.39: the device's clock never enters the record.
    expect(new Date(res.body.data.attendance.check_in_at).getTime())
      .toBeGreaterThanOrEqual(before - 1000);
  });

  it('accepts a fix just outside the polygon, inside the tolerance', async () => {
    // GPS under tree cover is routinely out by tens of metres (LI-2). A zero
    // tolerance fence would mark honest workers absent.
    const res = await as(workerUser).post('/api/v1/workers/attendance/check-in', JUST_OUTSIDE);
    expect(res.body.data.attendance.is_within_geofence).toBe(true);
    expect(Number(res.body.data.attendance.distance_m))
      .toBeLessThan(service.GEOFENCE_TOLERANCE_METRES);
  });

  it('records a far-away check-in, flags it, and tells the manager', async () => {
    const res = await as(workerUser).post('/api/v1/workers/attendance/check-in', FAR_AWAY);

    // ER20: recorded and flagged, never refused.
    expect(res.status).toBe(201);
    expect(res.body.data.attendance.is_within_geofence).toBe(false);
    expect(Number(res.body.data.attendance.distance_m)).toBeGreaterThan(1000);
    expect(res.body.message).toMatch(/outside the farm boundary/i);

    const feed = await as(manager).get('/api/v1/notifications?unreadOnly=true');
    expect(feed.body.data.notifications.some((n) => /Location mismatch/i.test(n.title))).toBe(true);
  });

  it('says "not checked" rather than "failed" when the parcel has no boundary', async () => {
    await registerWorker({ parcelId: noBoundaryParcelId, userId: otherWorkerUser.id });
    const res = await as(otherWorkerUser).post('/api/v1/workers/attendance/check-in',
      { parcelId: noBoundaryParcelId, ...INSIDE });

    // NULL, not false — accusing someone on the strength of missing data is wrong.
    expect(res.body.data.attendance.is_within_geofence).toBeNull();
  });

  it('records a check-in with no GPS fix at all', async () => {
    const res = await as(workerUser).post('/api/v1/workers/attendance/check-in', {});
    expect(res.status).toBe(201);
    expect(res.body.data.attendance.is_within_geofence).toBeNull();
  });

  it('keeps the first check-in of the day and never pays twice', async () => {
    const first = await as(workerUser).post('/api/v1/workers/attendance/check-in', INSIDE);
    const again = await as(workerUser).post('/api/v1/workers/attendance/check-in', FAR_AWAY);

    expect(again.status).toBe(201);
    expect(again.body.data.attendance.check_in_at)
      .toBe(first.body.data.attendance.check_in_at);
    // A second attempt from elsewhere must not overwrite the honest first one.
    expect(again.body.data.attendance.is_within_geofence).toBe(true);

    const { rows } = await pool.query(
      `SELECT COUNT(*)::int c FROM attendance a JOIN workers w ON w.id = a.worker_id
       WHERE w.user_id = $1 AND a.work_date = CURRENT_DATE`, [workerUser.id]);
    expect(rows[0].c).toBe(1);
  });

  it('refuses a check-in from someone with no worker record', async () => {
    const res = await as(otherWorkerUser).post('/api/v1/workers/attendance/check-in', INSIDE);
    expect(res.status).toBe(404);
  });

  it('is closed to managers and landowners', async () => {
    expect((await as(manager).post('/api/v1/workers/attendance/check-in', INSIDE)).status).toBe(403);
    expect((await as(owner).post('/api/v1/workers/attendance/check-in', INSIDE)).status).toBe(403);
  });

  it('rejects impossible coordinates', async () => {
    const res = await as(workerUser).post('/api/v1/workers/attendance/check-in',
      { lat: 991, lng: 73 });
    expect(res.status).toBe(422);
  });

  it('checks out, and will not check out twice', async () => {
    await as(workerUser).post('/api/v1/workers/attendance/check-in', INSIDE);

    const out = await as(workerUser).post('/api/v1/workers/attendance/check-out', {});
    expect(out.status).toBe(200);
    expect(out.body.data.attendance.check_out_at).not.toBeNull();
    expect(out.body.data.attendance.auto_checkout).toBe(false);

    expect((await as(workerUser).post('/api/v1/workers/attendance/check-out', {})).status).toBe(422);
  });
});

describe('late arrival', () => {
  it('decides present or late from the shift start on the server clock', () => {
    const worker = { shift_start: '08:00' };
    // 07:30 PKT = 02:30 UTC
    expect(service.arrivalStatus(worker, new Date(Date.UTC(2026, 0, 5, 2, 30))).status)
      .toBe('present');

    // 08:18 PKT = 03:18 UTC
    const late = service.arrivalStatus(worker, new Date(Date.UTC(2026, 0, 5, 3, 18)));
    expect(late.status).toBe('late');
    expect(late.lateByMinutes).toBe(18);
  });

  it('respects a shift start other than 8am', () => {
    const worker = { shift_start: '06:00' };
    // 07:00 PKT is late for a 6am shift, early for an 8am one.
    expect(service.arrivalStatus(worker, new Date(Date.UTC(2026, 0, 5, 2, 0))).status).toBe('late');
  });
});

describe('manager corrections', () => {
  let workerId;

  beforeEach(async () => {
    const w = await registerWorker({ userId: workerUser.id });
    workerId = w.body.data.worker.id;
  });

  it('records an absence by hand, with a reason', async () => {
    const res = await as(manager).post(`/api/v1/workers/${workerId}/attendance`,
      { status: 'absent', reason: 'Called in sick, no cover arranged' });

    expect(res.status).toBe(201);
    expect(res.body.data.attendance.status).toBe('absent');
    expect(res.body.data.attendance.override_by).toBe(manager.id);
    expect(res.body.data.attendance.override_at).not.toBeNull();
  });

  it('refuses a correction with no reason', async () => {
    const res = await as(manager).post(`/api/v1/workers/${workerId}/attendance`,
      { status: 'absent' });
    expect(res.status).toBe(422);
    expect(res.body.errors.find((e) => e.field === 'reason')).toBeDefined();
  });

  it('overrides an existing record and leaves a trace of who did it', async () => {
    await as(workerUser).post('/api/v1/workers/attendance/check-in', INSIDE);
    const board = await as(manager).get(`/api/v1/workers/attendance?parcelId=${parcelId}`);
    const attendanceId = board.body.data.attendance[0].id;

    const res = await as(manager).patch(`/api/v1/workers/attendance/${attendanceId}`,
      { status: 'late', reason: 'Arrived at 9, phone battery was flat' });

    expect(res.status).toBe(200);
    expect(res.body.data.attendance.status).toBe('late');
    expect(res.body.data.attendance.override_reason).toMatch(/battery/);
    expect(res.body.data.attendance.override_by).toBe(manager.id);
  });

  it('hides another farm’s attendance', async () => {
    await as(workerUser).post('/api/v1/workers/attendance/check-in', INSIDE);
    const res = await as(stranger).get(`/api/v1/workers/attendance?parcelId=${parcelId}`);
    expect(res.status).toBe(404);
  });
});

describe('wages', () => {
  let workerId;

  beforeEach(async () => {
    const w = await registerWorker({ userId: workerUser.id, dailyWagePkr: 900,
                                     lateDeductionPct: 25 });
    workerId = w.body.data.worker.id;
  });

  /** Write a month of attendance directly, so the maths can be pinned exactly. */
  async function seedMonth(rows) {
    for (const [day, status] of rows) {
      await pool.query(
        `INSERT INTO attendance (worker_id, parcel_id, work_date, status)
         VALUES ($1,$2,$3,$4)
         ON CONFLICT (worker_id, work_date) DO UPDATE SET status = EXCLUDED.status`,
        [workerId, parcelId, `2026-04-${String(day).padStart(2, '0')}`, status],
      );
    }
  }

  it('computes the month from attendance, with the working shown', async () => {
    await seedMonth([[1, 'present'], [2, 'present'], [3, 'late'], [4, 'absent'], [5, 'leave']]);

    const res = await as(manager).get(`/api/v1/workers/${workerId}/wages?month=2026-04-01`);
    expect(res.status).toBe(200);

    const d = res.body.data;
    // 2 x 900 present + 1 x 675 late + 0 + 0
    expect(d.totalPkr).toBe(2475);
    expect(d.daysWorked).toBe(3);

    const line = (s) => d.lines.find((l) => l.status === s);
    expect(line('present')).toMatchObject({ days: 2, perDayPkr: 900, totalPkr: 1800 });
    expect(line('late')).toMatchObject({ days: 1, perDayPkr: 675, totalPkr: 675 });
    expect(line('absent')).toMatchObject({ days: 1, perDayPkr: 0, totalPkr: 0 });
  });

  it('follows the deduction the manager set for that worker', async () => {
    await as(manager).patch(`/api/v1/workers/${workerId}`, { lateDeductionPct: 50 });
    await seedMonth([[1, 'late']]);

    const res = await as(manager).get(`/api/v1/workers/${workerId}/wages?month=2026-04-01`);
    expect(res.body.data.totalPkr).toBe(450);
  });

  it('lets a worker see their own pay without any parcel access', async () => {
    await seedMonth([[1, 'present']]);
    const res = await as(workerUser).get(`/api/v1/workers/${workerId}/wages?month=2026-04-01`);
    expect(res.status).toBe(200);
    expect(res.body.data.totalPkr).toBe(900);
  });

  it('shows one worker nothing of another’s pay', async () => {
    const res = await as(otherWorkerUser).get(`/api/v1/workers/${workerId}/wages`);
    expect(res.status).toBe(404);
  });

  it('counts only the month asked for', async () => {
    await seedMonth([[1, 'present'], [2, 'present']]);
    await pool.query(
      `INSERT INTO attendance (worker_id, parcel_id, work_date, status)
       VALUES ($1,$2,'2026-05-01','present')`, [workerId, parcelId]);

    const april = await as(manager).get(`/api/v1/workers/${workerId}/wages?month=2026-04-15`);
    expect(april.body.data.totalPkr).toBe(1800);
    expect(april.body.data.month).toBe('2026-04');
  });

  it('returns a month calendar for the worker', async () => {
    await seedMonth([[1, 'present'], [2, 'absent']]);
    const res = await as(manager).get(`/api/v1/workers/${workerId}/attendance?month=2026-04-01`);
    expect(res.body.data.attendance).toHaveLength(2);
    expect(res.body.data.attendance.map((a) => a.status)).toEqual(['present', 'absent']);
  });
});

describe('ratings', () => {
  it('needs real feedback, not one word', async () => {
    const w = await registerWorker();
    const id = w.body.data.worker.id;

    const tooShort = await as(manager).post(`/api/v1/workers/${id}/ratings`,
      { stars: 4, feedback: 'good' });
    expect(tooShort.status).toBe(422);

    const ok = await as(manager).post(`/api/v1/workers/${id}/ratings`,
      { stars: 4, feedback: 'Consistent and careful with the spraying equipment' });
    expect(ok.status).toBe(201);

    const list = await as(owner).get(`/api/v1/workers/${id}/ratings`);
    expect(list.body.data.ratings).toHaveLength(1);
  });

  it('records recommended training from the fixed list, with a note (M1 FE-7)', async () => {
    const id = (await registerWorker()).body.data.worker.id;
    const bad = await as(manager).post(`/api/v1/workers/${id}/ratings`,
      { stars: 3, feedback: 'Needs work on mixing the spray', trainingTopics: ['juggling'] });
    expect(bad.status).toBe(422);

    const ok = await as(manager).post(`/api/v1/workers/${id}/ratings`, {
      stars: 3, feedback: 'Needs work on mixing the spray',
      trainingTopics: ['pesticide_safety', 'pesticide_safety', 'machinery'], trainingNote: 'Sprayer calibration',
    });
    expect(ok.status).toBe(201);
    expect(ok.body.data.rating.training_topics).toEqual(['pesticide_safety', 'machinery']);

    const list = await as(owner).get(`/api/v1/workers/${id}/ratings`);
    expect(list.body.data.ratings[0]).toMatchObject({
      training_topics: ['pesticide_safety', 'machinery'], training_note: 'Sprayer calibration' });
  });

  it('shows the trend month by month, gaps included, with the latest training', async () => {
    const id = (await registerWorker()).body.data.worker.id;
    await as(manager).post(`/api/v1/workers/${id}/ratings`,
      { stars: 5, feedback: 'Excellent work at harvest time', trainingTopics: ['harvesting'] });

    const res = await as(owner).get(`/api/v1/workers/${id}/performance?months=3`);
    expect(res.status).toBe(200);
    const { months, latest_training: latest } = res.body.data;
    expect(months).toHaveLength(3);
    expect(months.map((m) => m.month)).toEqual([...months.map((m) => m.month)].sort());
    expect(months[2]).toMatchObject({ ratings: 1, avg_stars: 5 });
    expect(months[0]).toMatchObject({ ratings: 0, avg_stars: null });
    expect(latest.topics).toEqual(['harvesting']);

    expect((await as(stranger).get(`/api/v1/workers/${id}/performance`)).status).toBe(404);
  });
});

describe('auto checkout', () => {
  it('closes an open check-in after the working day, flagged as automatic', async () => {
    await registerWorker({ userId: workerUser.id });
    await as(workerUser).post('/api/v1/workers/attendance/check-in', INSIDE);

    // 19:00 PKT = 14:00 UTC, after the end of the working day.
    const res = await workerJobs.autoCheckOutWorkers({ now: new Date(Date.UTC(2026, 3, 1, 14, 0)) });
    expect(res.closed).toBe(1);

    const { rows } = await pool.query(
      `SELECT check_out_at, auto_checkout FROM attendance a JOIN workers w ON w.id = a.worker_id
       WHERE w.user_id = $1 AND a.work_date = CURRENT_DATE`, [workerUser.id]);
    expect(rows[0].check_out_at).not.toBeNull();
    // ER21: the system does not know when they left, so it says so.
    expect(rows[0].auto_checkout).toBe(true);

    // Idempotent.
    expect((await workerJobs.autoCheckOutWorkers({ now: new Date(Date.UTC(2026, 3, 1, 14, 0)) }))
      .closed).toBe(0);
  });

  it('leaves people alone while they are still working', async () => {
    await registerWorker({ userId: workerUser.id });
    await as(workerUser).post('/api/v1/workers/attendance/check-in', INSIDE);

    // 11:00 PKT = 06:00 UTC.
    const res = await workerJobs.autoCheckOutWorkers({ now: new Date(Date.UTC(2026, 3, 1, 6, 0)) });
    expect(res.closed).toBe(0);
    expect(res.skipped).toBe('before end of day');
  });
});

describe('hiring from the worker directory', () => {
  const directory = (q) => as(manager).get(
    `/api/v1/workers/directory${q ? `?q=${encodeURIComponent(q)}` : ''}`);
  const listed = (res, user) => res.body.data.workers.find((w) => w.id === user.id);

  beforeAll(async () => {
    // The manager's region comes from the parcels they run.
    await pool.query("UPDATE parcels SET location = 'Chak 7, Shujabad, Punjab' WHERE id = $1",
                     [parcelId]);
    await as(workerUser).put('/api/v1/workers/me/profile',
      { location: 'Shujabad, Multan', skills: ['Sprayer'], yearsExperience: 4 });
    await as(otherWorkerUser).put('/api/v1/workers/me/profile', { location: 'Lahore' });
  });

  afterAll(async () => {
    await pool.query('DELETE FROM worker_profiles WHERE user_id = ANY($1)',
                     [[workerUser.id, otherWorkerUser.id]]);
  });

  it('turns place names into region terms finer than a province', () => {
    expect(service.regionTerms(['Chak 7, Shujabad, Punjab', 'shujabad', null, '50%_off, Pakistan']))
      .toEqual(['Chak 7', 'Shujabad', '50off']);
  });

  it('lets a worker read and change their own profile', async () => {
    const res = await as(workerUser).get('/api/v1/workers/me/profile');
    expect(res.status).toBe(200);
    expect(res.body.data.profile.location).toBe('Shujabad, Multan');
    expect(res.body.data.profile.skills).toEqual(['Sprayer']);
    // Only a worker has one.
    expect((await as(manager).get('/api/v1/workers/me/profile')).status).toBe(403);
  });

  it('lists workers in the manager’s region, and only those, until something is searched', async () => {
    const res = await directory();
    expect(res.status).toBe(200);
    expect(res.body.data.region).toEqual(expect.arrayContaining(['Shujabad']));
    expect(listed(res, workerUser)).toMatchObject({ in_region: true, hired_parcels: [] });
    expect(listed(res, otherWorkerUser)).toBeUndefined();

    // A search reaches everyone on Cropsify, wherever they are.
    const lahore = await directory('Lahore');
    expect(listed(lahore, otherWorkerUser)).toMatchObject({ in_region: false });
  });

  it('is the manager’s screen, not the landowner’s', async () => {
    expect((await as(owner).get('/api/v1/workers/directory')).status).toBe(403);
  });

  it('hires a listed worker with their own name, and marks them hired', async () => {
    const res = await registerWorker({ userId: workerUser.id, fullName: 'Typed by the client' });
    expect(res.status).toBe(201);
    expect(res.body.data.worker.full_name).toBe('worker w');
    expect(res.body.data.worker.user_id).toBe(workerUser.id);

    expect(listed(await directory(), workerUser).hired_parcels).toEqual(['Worker plot']);
  });

  it('refuses to hire the same person onto the same parcel twice', async () => {
    await registerWorker({ userId: workerUser.id });
    const again = await registerWorker({ userId: workerUser.id });
    expect(again.status).toBe(409);
    expect(again.body.message).toMatch(/already works on this parcel/);
  });

  it('respects a worker who is not taking on work', async () => {
    await as(workerUser).put('/api/v1/workers/me/profile', { isAvailable: false });
    try {
      expect(listed(await directory(), workerUser)).toBeUndefined();
      expect((await registerWorker({ userId: workerUser.id })).status).toBe(409);
    } finally {
      await as(workerUser).put('/api/v1/workers/me/profile', { isAvailable: true });
    }
  });
});
