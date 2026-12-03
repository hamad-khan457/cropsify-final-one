/**
 * The wire contract between this API and the Flutter app.
 *
 * The Dart models read specific snake_case keys out of these payloads. Nothing
 * else checks that the two agree: the backend tests assert behaviour, the Flutter
 * tests parse a hand-written fixture, and a renamed column would pass both while
 * silently emptying a screen.
 *
 * Each assertion below names the Dart file that depends on it. If one fails,
 * either the API changed or the model did — and the other has to change with it.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

// Invitations now wait for the email to be sent. Stand in for the mail server:
// a test run must not send real mail from the project's account.
const mailer = require('../src/utils/email.utils');
const sendInvite = jest.spyOn(mailer, 'sendManagerInviteEmail').mockResolvedValue();
const satelliteJobs = require('../src/jobs/satellite.jobs');

let owner; let manager;
let parcelId; let taskId; let unmanagedParcelId;

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} wire`, `wire-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:  (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  put:  (p, b) => request(app).put(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

beforeAll(async () => {
  await pool.query('SELECT postgis_version()');
  owner = await makeUser('landowner');
  manager = await makeUser('manager');

  parcelId = (await as(owner).post('/api/v1/parcels',
    { name: 'Wire plot', coordinates: SQUARE })).body.data.parcel.id;
  await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
  // Invitations go to a parcel with no manager: a managed one is not on offer.
  unmanagedParcelId = (await as(owner).post('/api/v1/parcels',
    { name: 'Wire plot (unmanaged)', coordinates: SQUARE })).body.data.parcel.id;

  taskId = (await as(owner).post('/api/v1/tasks', {
    parcelId, title: 'Apply urea', instructions: 'One bag per acre.',
    assignedTo: manager.id, priority: 'high', dueAt: '2026-12-01T09:00:00.000Z',
  })).body.data.task.id;

  await as(manager).post(`/api/v1/tasks/${taskId}/subtasks`, { title: 'Open canal gates' });
});

afterAll(async () => {
  for (const u of [owner, manager]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

/** Assert every key a Dart model reads is present on the payload. */
function expectKeys(payload, keys, dartFile) {
  const missing = keys.filter((k) => !(k in payload));
  expect({ dartFile, missing }).toEqual({ dartFile, missing: [] });
}

describe('the envelope every repository unwraps', () => {
  it('is { success, message, data } on success', async () => {
    const res = await as(owner).get('/api/v1/tasks');
    // ApiService._parse returns body; each repository then reads res['data'].
    expect(res.body).toHaveProperty('success', true);
    expect(res.body).toHaveProperty('message');
    expect(res.body).toHaveProperty('data');
  });

  it('is { success, message, errors[{field,message}] } on a field failure', async () => {
    const res = await as(owner).post('/api/v1/tasks', { parcelId, title: '' });
    expect(res.status).toBe(422);
    // AppException.errorFor(field) walks exactly this shape.
    expect(Array.isArray(res.body.errors)).toBe(true);
    expect(res.body.errors[0]).toHaveProperty('field');
    expect(res.body.errors[0]).toHaveProperty('message');
  });
});

describe('tasks — data/models/task_model.dart', () => {
  it('a list row carries what TaskModel.fromJson and toTaskItem() read', async () => {
    const res = await as(owner).get(`/api/v1/tasks?parcelId=${parcelId}`);
    expect(res.status).toBe(200);
    expect(res.body.data).toHaveProperty('tasks');

    expectKeys(res.body.data.tasks[0], [
      'id', 'parcel_id', 'parcel_name', 'title', 'instructions', 'priority',
      'status', 'due_at', 'source', 'assigned_to', 'assignee_name',
      'escalated_at', 'submitted_at', 'approved_at', 'created_at',
      // The list endpoint reports counts rather than the collections.
      'subtask_count', 'subtasks_done',
    ], 'task_model.dart');
  });

  it('a detail row carries the nested collections', async () => {
    const res = await as(owner).get(`/api/v1/tasks/${taskId}`);
    const task = res.body.data.task;

    expectKeys(task, ['subtasks', 'events', 'attachments'], 'task_model.dart');
    expectKeys(task.subtasks[0], ['id', 'task_id', 'title', 'details',
      'assigned_worker_id', 'is_done', 'done_at'], 'task_model.dart SubtaskModel');
    expectKeys(task.events[0], ['id', 'action', 'from_status', 'to_status',
      'note', 'created_at'], 'task_model.dart TaskEventModel');

    // boundary must never reach a client, and TaskModel does not read it.
    expect(task).not.toHaveProperty('boundary');
  });

  it('uses the status strings TaskModel._status maps', async () => {
    const res = await as(owner).get(`/api/v1/tasks/${taskId}`);
    expect(['pending', 'in_progress', 'done', 'pending_review',
            'approved', 'needs_redo', 'cancelled']).toContain(res.body.data.task.status);
    expect(['high', 'medium', 'low']).toContain(res.body.data.task.priority);
    expect(['landowner', 'manager', 'calendar', 'satellite', 'weather', 'disease'])
      .toContain(res.body.data.task.source);
  });

  it('wraps a created task as data.task, the way TaskRepository._task unwraps it', async () => {
    const res = await as(owner).post('/api/v1/tasks', { parcelId, title: 'Shape check' });
    expect(res.body.data).toHaveProperty('task');
    expect(res.body.data.task).toHaveProperty('id');
  });

  it('wraps a subtask as data.subtask', async () => {
    const res = await as(manager).post(`/api/v1/tasks/${taskId}/subtasks`,
      { title: 'Another job' });
    expect(res.body.data).toHaveProperty('subtask');
  });
});

describe('managers — data/models/manager_model.dart', () => {
  it('a search row carries what ManagerModel.fromJson reads', async () => {
    await as(manager).put('/api/v1/managers/me/profile',
      { location: 'Rawalpindi', yearsExperience: 8, specializations: ['Wheat'] });

    const res = await as(owner).get('/api/v1/managers/search');
    expect(res.body.data).toHaveProperty('managers');

    expectKeys(res.body.data.managers[0], [
      'id', 'full_name', 'phone', 'location', 'years_experience',
      'specializations', 'bio', 'is_available',
      'avg_rating', 'rating_count', 'assigned_parcels',
    ], 'manager_model.dart');
  });

  it('an assignment row carries manager_id, which is how the model tells them apart', async () => {
    const res = await as(owner).get(`/api/v1/managers/assignments?parcelId=${parcelId}`);
    expect(res.body.data).toHaveProperty('assignments');

    const row = res.body.data.assignments[0];
    // ManagerModel keys off `manager_id ?? id`; without this the assignment's own
    // id would be used as the manager's and every later call would 404.
    expectKeys(row, ['id', 'manager_id', 'full_name', 'permission_level',
      'max_expense_amount', 'can_create_tasks'], 'manager_model.dart');
    expect(row.manager_id).not.toBe(row.id);
  });

  it('performance carries scoreBasis, which the model needs to caveat the score',
    async () => {
      const res = await as(owner).get(`/api/v1/managers/${manager.id}/performance`);
      expectKeys(res.body.data, ['managerId', 'score', 'scoreBasis', 'components',
        'assignedParcels', 'tasks', 'ratings'], 'manager_model.dart ManagerPerformance');
      expectKeys(res.body.data.scoreBasis, ['weights', 'measuredComponents', 'coverage'],
        'manager_model.dart ManagerPerformance');
    });

  it('me/parcels carries what AssignedParcel reads', async () => {
    const res = await as(manager).get('/api/v1/managers/me/parcels');
    expectKeys(res.body.data.parcels[0], ['id', 'name', 'location', 'area_acres',
      'active_crop', 'ndvi_score', 'permission_level', 'max_expense_amount',
      'can_create_tasks', 'owner_name'], 'manager_model.dart AssignedParcel');
  });

  it('an invitation returns its token exactly once, as data.token', async () => {
    const res = await as(owner).post('/api/v1/managers/invitations',
      { parcelId: unmanagedParcelId, email: `invite-${Date.now()}@example.test` });
    expect(res.body.data).toHaveProperty('invitation');
    expect(res.body.data).toHaveProperty('token');
    expect(res.body.data.token).toMatch(/^[0-9a-f]{64}$/);
  });

  it('returns the link it emailed, which the app displays verbatim', async () => {
    const res = await as(owner).post('/api/v1/managers/invitations',
      { parcelId: unmanagedParcelId, email: `invite-link-${Date.now()}@example.test` });

    // The app has no way to know FRONTEND_URL, and the email is fire-and-forget
    // by design — so if the landowner is not shown this link, a silently failed
    // SMTP host means a lost invitation with no second copy of the token.
    expect(res.body.data.link).toContain(res.body.data.token);
    expect(res.body.data.link).toContain('/invite/');
  });

  it('a profile carries the email the manager profile screen shows', async () => {
    const res = await as(owner).get(`/api/v1/managers/${manager.id}`);
    expectKeys(res.body.data.manager, ['id', 'full_name', 'email', 'phone', 'location',
      'years_experience', 'specializations', 'bio', 'is_available', 'avg_rating',
      'rating_count'], 'manager_model.dart');
  });

  it('an invitation with a budget returns it as data.budget, what BudgetModel reads', async () => {
    const res = await as(owner).post('/api/v1/managers/invitations',
      { parcelId: unmanagedParcelId, email: `invite-budget-${Date.now()}@example.test`, budgetPkr: 40000 });
    expectKeys(res.body.data.budget, ['id', 'parcel_id', 'season', 'amount_pkr'],
      'finance_model.dart BudgetModel');
    // The finance tests below open their own budget for this parcel and season.
    await pool.query('DELETE FROM budgets WHERE id = $1', [res.body.data.budget.id]);
  });
});

describe('the two type traps the Dart models guard against', () => {
  it('sends DECIMAL as a string, which is why every number goes through _d()', async () => {
    const res = await as(owner).get('/api/v1/parcels');
    const area = res.body.data.parcels[0].area_acres;
    // Casting instead of parsing would make "1.040" > 2 quietly false.
    expect(typeof area).toBe('string');
    expect(Number.isFinite(Number(area))).toBe(true);
  });

  it('sends DATE as a calendar date, not a shifted timestamp', async () => {
    await as(owner).post('/api/v1/finance/budgets',
      { parcelId, season: 'Rabi 2026-27', amountPkr: 100000 });
    const res = await as(owner).get(`/api/v1/plans/calendar?parcelId=${parcelId}`);
    expect(res.status).toBe(200);

    // A DATE parsed to local midnight serialises a day early for any client east
    // of UTC — see the type parser in config/database.js.
    const { rows } = await pool.query(`SELECT '2026-11-01'::date AS d`);
    expect(rows[0].d).toBe('2026-11-01');
  });

  it('sends counts as numbers, not strings', async () => {
    const res = await as(owner).get(`/api/v1/tasks?parcelId=${parcelId}`);
    // ::int casts in the SQL are what keep these numeric.
    expect(typeof res.body.data.tasks[0].subtask_count).toBe('number');
  });
});

describe('attachments — the two-step upload TaskRepository.attachProof performs', () => {
  it('takes the file as `file` with a `kind`, and returns data.attachment.id', async () => {
    const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(32, 1)]);

    const upload = await request(app).post('/api/v1/attachments')
      .set('Authorization', `Bearer ${manager.token}`)
      .field('kind', 'task_proof')
      .attach('file', JPEG, { filename: 'proof.jpg', contentType: 'image/jpeg' });

    expect(upload.status).toBe(201);
    expect(upload.body.data).toHaveProperty('attachment');
    expect(upload.body.data.attachment).toHaveProperty('id');

    const attach = await as(manager).post(`/api/v1/tasks/${taskId}/attachments`,
      { attachmentId: upload.body.data.attachment.id });
    expect(attach.status).toBe(201);
    expect(attach.body.data.task.attachments.length).toBeGreaterThan(0);
  });
});

describe('finance — data/models/finance_model.dart', () => {
  const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(32, 1)]);

  async function receiptId() {
    const res = await request(app).post('/api/v1/attachments')
      .set('Authorization', `Bearer ${manager.token}`)
      .field('kind', 'expense_receipt')
      .attach('file', JPEG, { filename: 'r.jpg', contentType: 'image/jpeg' });
    return res.body.data.attachment.id;
  }

  beforeAll(async () => {
    await as(owner).post('/api/v1/finance/budgets',
      { parcelId, season: 'Rabi 2026-27', amountPkr: 100000 });

    await as(manager).post('/api/v1/finance/expenses', {
      parcelId, category: 'fertiliser', amountPkr: 8400,
      description: 'Two bags of DAP and three of urea for the Rabi sowing on the east block',
      receiptAttachmentId: await receiptId(),
    });
  });

  it('an expense row carries what ExpenseModel.fromJson reads', async () => {
    const res = await as(owner).get(`/api/v1/finance/expenses?parcelId=${parcelId}`);
    expectKeys(res.body.data.expenses[0], [
      'id', 'parcel_id', 'parcel_name', 'budget_id', 'submitted_by', 'submitted_by_name',
      'category', 'amount_pkr', 'description', 'receipt_attachment_id', 'vendor_id',
      'vendor_name', 'status', 'reviewed_by', 'reviewed_at', 'review_note',
      'is_possible_duplicate', 'duplicate_of', 'submitted_at',
    ], 'finance_model.dart ExpenseModel');
  });

  it('a budget row carries the utilisation the server derived', async () => {
    const res = await as(owner).get(`/api/v1/finance/budgets?parcelId=${parcelId}`);
    expectKeys(res.body.data.budgets[0], [
      'id', 'parcel_id', 'parcel_name', 'season', 'amount_pkr', 'spent_pkr',
      'pending_pkr', 'remaining_pkr', 'utilisation_pct', 'projected_pct',
      'alert_threshold_pct', 'over_threshold',
    ], 'finance_model.dart BudgetModel');
  });

  it('the summary is camelCase while the rows are snake_case', async () => {
    // Composed in the service rather than coming straight from SQL. Both models
    // assume this split; swapping either would empty a screen silently.
    const res = await as(owner).get(`/api/v1/finance/summary?parcelId=${parcelId}`);
    expectKeys(res.body.data, ['approvedPkr', 'pendingPkr', 'rejectedPkr',
      'pendingCount', 'flaggedCount', 'allocatedPkr', 'remainingPkr',
      'byCategory', 'budgets'], 'finance_model.dart FinanceSummary');
  });

  it('answers a threshold-crossing approval with 409 and the figures', async () => {
    const big = await as(manager).post('/api/v1/finance/expenses', {
      parcelId, category: 'labour', amountPkr: 95000,
      description: 'Harvest labour for the whole block, twelve workers for four days',
      receiptAttachmentId: await receiptId(),
    });

    const blocked = await as(owner).post(
      `/api/v1/finance/expenses/${big.body.data.expense.id}/approve`, {});

    // FinanceRepository.approveExpense retries with confirm:true, but only once
    // the landowner has actually seen this.
    expect(blocked.status).toBe(409);
    expect(blocked.body.code).toBe('BUDGET_THRESHOLD');
    expect(blocked.body).toHaveProperty('afterPct');
  });
});

describe('workers — data/models/worker_model.dart', () => {
  let workerId;

  beforeAll(async () => {
    workerId = (await as(manager).post('/api/v1/workers', {
      parcelId, fullName: 'Abdul Rehman', phone: '03001234567',
      skill: 'General field worker', dailyWagePkr: 900,
    })).body.data.worker.id;
  });

  it('a worker row carries what WorkerModel.fromJson reads', async () => {
    const res = await as(manager).get(`/api/v1/workers?parcelId=${parcelId}`);
    expectKeys(res.body.data.workers[0], [
      'id', 'parcel_id', 'parcel_name', 'user_id', 'full_name', 'phone', 'skill',
      'daily_wage_pkr', 'late_deduction_pct', 'shift_start',
      'today_status', 'today_check_in', 'today_check_out', 'today_within_geofence',
      'avg_rating', 'days_present_this_month',
    ], 'worker_model.dart WorkerModel');
  });

  it('keeps today_within_geofence three-state', async () => {
    const res = await as(manager).get(`/api/v1/workers?parcelId=${parcelId}`);
    const v = res.body.data.workers[0].today_within_geofence;
    // null is "could not check", not "failed". WorkerModel reads it with `is bool`
    // rather than `== true` so null survives rather than becoming an accusation.
    expect(v === null || typeof v === 'boolean').toBe(true);
  });

  it('an attendance row carries what AttendanceModel reads', async () => {
    await as(manager).post(`/api/v1/workers/${workerId}/attendance`,
      { status: 'absent', reason: 'Called in sick, no cover arranged' });

    const res = await as(manager).get(`/api/v1/workers/attendance?parcelId=${parcelId}`);
    expectKeys(res.body.data.attendance[0], [
      'id', 'worker_id', 'parcel_id', 'work_date', 'check_in_at', 'check_out_at',
      'status', 'check_in_lat', 'check_in_lng', 'is_within_geofence', 'distance_m',
      'auto_checkout', 'override_by', 'override_reason', 'full_name',
    ], 'worker_model.dart AttendanceModel');

    // A DATE, so a calendar date — never a timestamp that reads a day early.
    expect(res.body.data.attendance[0].work_date).toMatch(/^\d{4}-\d{2}-\d{2}$/);
  });

  it('a wage statement carries its breakdown, not just a total', async () => {
    const res = await as(manager).get(`/api/v1/workers/${workerId}/wages`);
    expectKeys(res.body.data, ['workerId', 'workerName', 'month', 'dailyWagePkr',
      'lateDeductionPct', 'lines', 'daysWorked', 'locationMismatches', 'totalPkr'],
      'worker_model.dart WageStatement');
    expectKeys(res.body.data.lines[0], ['status', 'days', 'perDayPkr', 'totalPkr'],
      'worker_model.dart WageLine');
  });
});

describe('messages, weather, feed and dashboard — data/models/farm_models.dart', () => {
  let threadId;

  beforeAll(async () => {
    threadId = (await as(owner).post('/api/v1/messages/threads',
      { parcelId, managerId: manager.id })).body.data.thread.id;
    await as(owner).post(`/api/v1/messages/threads/${threadId}`, { body: 'Shape check' });
  });

  it('a thread row names the other party, whichever side is asking', async () => {
    const res = await as(manager).get('/api/v1/messages/threads');
    expect(res.body.data).toHaveProperty('unreadTotal');
    expectKeys(res.body.data.threads[0], [
      'id', 'parcel_id', 'parcel_name', 'other_user_id', 'other_user_name',
      'other_user_role', 'last_message', 'last_message_at', 'unread_count',
    ], 'farm_models.dart ThreadModel');
    // The manager is asking, so the other party is the landowner.
    expect(res.body.data.threads[0].other_user_id).toBe(owner.id);
  });

  it('a message row carries what MessageModel reads', async () => {
    const res = await as(owner).get(`/api/v1/messages/threads/${threadId}`);
    expectKeys(res.body.data, ['thread', 'messages'], 'farm_models.dart');
    expectKeys(res.body.data.messages[0], ['id', 'thread_id', 'sender_id',
      'sender_name', 'body', 'read_at', 'created_at'], 'farm_models.dart MessageModel');
  });

  it('weather says it has no data rather than returning an empty shape', async () => {
    const res = await as(owner).get(`/api/v1/weather/parcels/${parcelId}`);
    expectKeys(res.body.data, ['parcelId', 'current', 'forecast', 'alerts', 'hasData'],
      'farm_models.dart ParcelWeather');
    // Never polled in this run. The app must be told, not shown an empty chart
    // that reads as calm weather.
    expect(res.body.data.hasData).toBe(false);
    expect(res.body.data.current).toBeNull();
  });

  it('the parcel switcher row carries what ParcelWeatherSummary reads', async () => {
    const res = await as(owner).get('/api/v1/weather/parcels');
    expect(res.body.data).toHaveProperty('parcels');
    expectKeys(res.body.data.parcels[0], ['parcel_id', 'name', 'location', 'temp_c',
      'condition', 'condition_code', 'observed_at', 'open_alerts', 'ageMinutes'],
    'farm_models.dart ParcelWeatherSummary');
  });

  it('the advisory, spray windows and history carry what their models read', async () => {
    const weatherService = require('../src/modules/weather/weather.service');
    const weatherRepo = require('../src/modules/weather/weather.repository');
    const today = weatherService.karachiDate(new Date());
    const day = (offset) => weatherService.addDays(today, offset);

    // A planted parcel with a week of recorded days, a forecast, one archived
    // day and one past season — enough for every nested object to appear.
    const { rows: [plan] } = await pool.query(
      `INSERT INTO seasonal_plans (parcel_id, crop_id, crop_name, season, sowing_date,
                                   harvest_date, generated_from)
       VALUES ($1, 'wheat', 'Wheat', 'rabi', $2, $3, $4) RETURNING id`,
      [parcelId, day(-70), day(80), JSON.stringify({ stageBoundaries: [
        { stage: 'initial', startDay: 0, endDay: 20 },
        { stage: 'development', startDay: 20, endDay: 50 },
        { stage: 'mid_season', startDay: 50, endDay: 110 },
        { stage: 'late_season', startDay: 110, endDay: 150 }] })]);
    await pool.query(
      `INSERT INTO plan_activities (plan_id, activity_type, title, scheduled_date, original_date,
                                    reschedule_reason)
       VALUES ($1, 'fertilisation', 'Top-dress urea', $2, $3, 'Moved: rain')`,
      [plan.id, day(2), day(0)]);
    for (let i = -10; i <= 3; i += 1) {
      await weatherRepo.upsertForecast(parcelId, {
        forecastDate: day(i), minC: 12, maxC: 26, meanC: 19, humidityPct: 55, windKmh: 9,
        rainMm: 0, rainProbabilityPct: 5, et0Mm: 4, condition: 'clear sky', conditionCode: 'Clear',
        hourly: [6, 7, 8, 9].map((hour) => ({ hour, windKmh: 4, rainProbabilityPct: 0, rainMm: 0 })),
      });
    }
    await weatherRepo.upsertArchivedDay(parcelId, {
      forecastDate: day(-30), minC: 10, maxC: 24, meanC: 17, humidityPct: 60, rainMm: 3, et0Mm: 3,
    });
    await pool.query(
      `INSERT INTO crop_history (parcel_id, crop_name, season, year, yield_mds)
       VALUES ($1, 'Wheat', 'rabi', $2, 40)`, [parcelId, Number(today.slice(0, 4))]);

    const wheat = { name_en: 'Wheat', kc: { initial: 0.4, mid: 1.15, end: 0.3 },
                    temperature_c: { absolute_min: 3, absolute_max: 35, optimum_max: 25 },
                    rooting_depth_m: { min: 1.5 }, depletion_fraction_p: 0.55 };
    // The controller serves exactly this object; the crop record is stubbed so
    // the water balance appears without the agro service.
    const adv = await weatherService.cropAdvisory(owner.id, parcelId,
      { cropLoader: async () => wheat });
    expectKeys(adv, ['parcelId', 'crop', 'stage', 'kc', 'general', 'advisories',
      'waterBalance', 'calendarChanges', 'hasData'], 'farm_models.dart WeatherAdvisory');
    expectKeys(adv.crop, ['id', 'name'], 'farm_models.dart WeatherAdvisory.crop');
    expectKeys(adv.advisories[0], ['id', 'kind', 'severity', 'title', 'detail', 'basis'],
      'farm_models.dart AdvisoryItem');
    expectKeys(adv.waterBalance, ['decision', 'since', 'cropUseMm', 'effectiveRainMm',
      'depletionMm', 'readilyAvailableMm', 'daysUntilNeeded'], 'farm_models.dart WaterBalance');
    expectKeys(adv.calendarChanges[0], ['id', 'title', 'activity_type', 'original_date',
      'scheduled_date', 'reschedule_reason'], 'farm_models.dart CalendarChange');

    // Over the wire too — same envelope, served without the stubbed crop.
    const viaApi = await as(manager).get(`/api/v1/weather/parcels/${parcelId}/advisory`);
    expectKeys(viaApi.body.data, ['parcelId', 'general', 'advisories', 'calendarChanges'],
      'farm_models.dart WeatherAdvisory');

    const spray = await as(owner).get(`/api/v1/weather/parcels/${parcelId}/spray-windows`);
    expectKeys(spray.body.data.windows[0], ['date', 'rating', 'reasons', 'windKmh', 'rainMm',
      'rainProbabilityPct', 'bestWindow'], 'farm_models.dart SprayWindow');
    expectKeys(spray.body.data.windows[0].bestWindow, ['from', 'to'],
      'farm_models.dart SprayWindow.bestWindow');

    const hist = await as(owner).get(`/api/v1/weather/parcels/${parcelId}/history`);
    expectKeys(hist.body.data, ['from', 'to', 'days', 'months', 'totals', 'seasons',
      'thisSeason'], 'farm_models.dart WeatherHistory');
    expectKeys(hist.body.data.totals, ['daysRecorded', 'rainMm', 'rainyDays', 'meanTempC',
      'maxTempC', 'minTempC'], 'farm_models.dart WeatherHistory.totals');
    expectKeys(hist.body.data.days[0], ['day', 'avgTempC', 'minTempC', 'maxTempC', 'rainMm',
      'source'], 'farm_models.dart HistoryDay');
    expectKeys(hist.body.data.months[0], ['month', 'rainMm', 'meanTempC', 'maxTempC',
      'minTempC', 'daysRecorded'], 'farm_models.dart HistoryMonth');
    expectKeys(hist.body.data.seasons[0], ['cropName', 'season', 'year', 'yieldMds', 'rainMm',
      'meanTempC', 'daysRecorded', 'complete'], 'farm_models.dart HistorySeason');
    expectKeys(hist.body.data.thisSeason, ['season', 'from', 'to', 'rainMm', 'meanTempC',
      'normalRainMm', 'normalMeanTempC', 'rainDiffPct', 'tempDiffC', 'comparedSeasons'],
    'farm_models.dart ThisSeason');

    await pool.query('DELETE FROM seasonal_plans WHERE id = $1', [plan.id]);
  });

  it('the notification feed carries what NotificationModel reads', async () => {
    const res = await as(manager).get('/api/v1/notifications');
    expect(res.body.data).toHaveProperty('unreadCount');
    expectKeys(res.body.data.notifications[0], ['id', 'type', 'title', 'body',
      'entity_type', 'entity_id', 'is_read', 'created_at'],
      'farm_models.dart NotificationModel');
  });

  it('the dashboard nests its counters the way DashboardData unpacks them', async () => {
    const res = await as(owner).get('/api/v1/dashboard');
    expectKeys(res.body.data, ['parcels', 'tasks', 'finance', 'alerts', 'workers',
      'calendar', 'unread'], 'farm_models.dart DashboardData');
    expectKeys(res.body.data.tasks, ['pending', 'overdue', 'awaitingReview'],
      'farm_models.dart DashboardData');
    expectKeys(res.body.data.finance, ['pendingExpenses', 'pendingAmountPkr',
      'allocatedPkr', 'spentPkr', 'utilisationPct'], 'farm_models.dart DashboardData');
  });

  it('the briefing carries headline, lines and needsAttention', async () => {
    const res = await as(owner).get('/api/v1/dashboard/briefing');
    expectKeys(res.body.data, ['headline', 'lines', 'needsAttention', 'overview'],
      'farm_models.dart Briefing');
    if (res.body.data.lines.length) {
      expectKeys(res.body.data.lines[0], ['kind', 'tone', 'text'],
        'farm_models.dart BriefingLine');
    }
  });

  it('the risk log carries what RiskEntry reads', async () => {
    const riskService = require('../src/modules/risks/risk.service');
    await riskService.record({
      parcelId, source: 'weather', riskType: 'heavy_rain', severity: 'critical',
      headline: 'Heavy rain expected', actionTaken: 'Alert raised.',
      dedupeKey: `wire:${Date.now()}`,
    });

    const res = await as(owner).get(`/api/v1/risks?parcelId=${parcelId}`);
    expectKeys(res.body.data.risks[0], ['id', 'parcel_id', 'parcel_name', 'source',
      'risk_type', 'severity', 'headline', 'detail', 'action_taken', 'task_id',
      'assigned_to_name', 'status', 'detected_at', 'resolved_at', 'resolution_note'],
      'farm_models.dart RiskEntry');
  });

  it('the crop calendar returns an activities envelope', async () => {
    // The activity keys themselves are asserted in plans.test.js, where a plan
    // exists. What matters here is that the envelope is the shape FarmRepository
    // unwraps.
    const res = await as(owner).get(`/api/v1/plans/calendar?parcelId=${parcelId}`);
    expect(res.status).toBe(200);
    expect(Array.isArray(res.body.data.activities)).toBe(true);
  });
});

describe('scans — data/models/scan_result_model.dart', () => {
  const RESULT = {
    disease: 'Wheat Yellow Rust',
    rawLabel: 'wheat__yellow_rust',
    confidence: 88.2,
    status: 'danger',
    crop: 'wheat',
    top5: [
      { disease: 'Wheat Yellow Rust', raw_label: 'wheat__yellow_rust', confidence: 88.2, status: 'danger' },
    ],
  };

  it('POST /scan/predict answers flat, not in the envelope', async () => {
    const res = await as(owner).post('/api/v1/scan/predict', { ...RESULT, parcelId });
    expect(res.status).toBe(200);

    // ScanRepository.record() reads res['id'] straight off the body. This
    // endpoint predates the envelope and the client has never unwrapped it —
    // wrapping it now would leave every scan without a server id.
    expect(res.body).not.toHaveProperty('data');
    expectKeys(res.body, ['id', 'disease', 'raw_label', 'confidence', 'status', 'top5',
      'created_at', 'agent'], 'scan_result_model.dart ScanResultModel.fromApi');
    // ScanRepository.record() passes `agent` to withServerId(), which reads these
    // three to hide the second "Create treatment task" (the disease agent, ER27).
    if (res.body.agent) {
      expectKeys(res.body.agent, ['action', 'task_id', 'message'],
        'scan_result_model.dart ScanResultModel.withServerId');
    }
  });

  it('history carries parcel_id and crop, and a numeric confidence', async () => {
    const res = await as(owner).get('/api/v1/scan/history');
    const scan = res.body.data.scans[0];

    expectKeys(scan, ['id', 'parcel_id', 'crop', 'disease', 'raw_label', 'confidence',
      'status', 'top5', 'created_at'], 'scan_result_model.dart ScanResultModel.fromApi');

    // (confidence as num).toDouble() in Dart throws on a String, and pg returns
    // DECIMAL as one unless the repository parses it back.
    expect(typeof scan.confidence).toBe('number');
    expectKeys(scan.top5[0], ['disease', 'raw_label', 'confidence', 'status'],
      'scan_result_model.dart ScanCandidate.fromJson');
  });
});

describe('satellite — data/models/satellite_model.dart', () => {
  // Filled by the real job and the real satellite service over synthetic passes
  // on the parcel's real 10 m grid: an 80 m stressed square in a healthy field,
  // one week apart. (Imagery download is the service's own test suite's job.)
  beforeAll(async () => {
    const { rows: grid } = await pool.query(
      `WITH b AS (SELECT ST_Transform(boundary, 32643) AS g FROM parcels WHERE id = $1)
       SELECT ST_X(ST_Transform(ST_Centroid(c.geom), 4326)) AS lon, ST_Y(ST_Transform(ST_Centroid(c.geom), 4326)) AS lat,
              ST_X(ST_Centroid(c.geom)) AS e, ST_Y(ST_Centroid(c.geom)) AS n
       FROM b, ST_SquareGrid(10, b.g) c WHERE ST_Intersects(ST_Centroid(c.geom), b.g)`, [parcelId],
    );
    const mid = (k) => Math.round(((Math.min(...grid.map((p) => p[k])) + Math.max(...grid.map((p) => p[k]))) / 2) / 10) * 10;
    const [cx, cy] = [mid('e'), mid('n')];
    const patch = (p) => Math.abs(p.e - cx) < 40 && Math.abs(p.n - cy) < 40;
    const day = (offset) => new Date(Date.now() + offset * 86400000).toISOString().slice(0, 10);
    const passOf = (d, stressed) => ({
      acquiredOn: d, acquiredAt: new Date(`${d}T05:55:00Z`), imageIds: [`WIRE_${d}`],
      pixels: grid.map((p) => [p.lon, p.lat, ...(stressed && patch(p) ? [0.143, -0.1] : [0.818, 0.2])]),
    });
    const passes = [passOf(day(-8), false), passOf(day(-3), true)];
    await satelliteJobs.pollSatellite({
      provider: { isConfigured: () => true, fetchScenes: async () => passes },
      parcelIds: [parcelId], intervalDays: 0, now: new Date(Date.now() + 1000),
    });
  });

  afterAll(async () => {
    await pool.query('DELETE FROM risk_log WHERE parcel_id = $1', [parcelId]);
    await pool.query('DELETE FROM satellite_scenes WHERE parcel_id = $1', [parcelId]);
    await pool.query('DELETE FROM satellite_parcel_status WHERE parcel_id = $1', [parcelId]);
  });

  it('health carries the scene, its pixels, the zones and the limitations', async () => {
    const res = await as(owner).get(`/api/v1/satellite/parcels/${parcelId}`);
    const d = res.body.data;
    expectKeys(d, ['parcelId', 'hasData', 'monitoring', 'scene', 'latest_pass', 'age_days',
      'stale', 'zones', 'thresholds', 'limitations'], 'satellite_model.dart SatelliteHealth.fromJson');
    expectKeys(d.monitoring, ['status', 'last_success_at'], 'satellite_model.dart SatelliteHealth.fromJson');
    expectKeys(d.latest_pass, ['acquired_on', 'status', 'cloud_pct'], 'satellite_model.dart SatelliteHealth.fromJson');
    expectKeys(d.thresholds, ['stressed_below', 'healthy_from'], 'satellite_model.dart SatelliteHealth.fromJson');
    expectKeys(d.scene, ['id', 'acquired_on', 'status', 'cloud_pct', 'pixel_size_m', 'pixel_count',
      'ndvi_mean', 'ndvi_min', 'ndvi_max', 'ndmi_mean', 'stressed_pct', 'pixels'],
    'satellite_model.dart SatelliteScene.fromJson');

    // SatellitePixel.fromList reads a positional [lon, lat, ndvi, ndmi], not an object.
    expect(Array.isArray(d.scene.pixels[0])).toBe(true);
    expect(d.scene.pixels[0]).toHaveLength(4);
    // acquired_on is shown verbatim; a timestamp here would print a day early in UTC+5.
    expect(d.scene.acquired_on).toMatch(/^\d{4}-\d{2}-\d{2}$/);

    expect(d.zones).toHaveLength(1);
    expectKeys(d.zones[0], ['id', 'zone_no', 'lat', 'lng', 'area_ha', 'mean_ndvi', 'mean_ndmi',
      'prev_mean_ndvi', 'prev_acquired_on', 'ndvi_drop_pct', 'rest_mean_ndvi', 'severity',
      'likely_cause', 'confirmed', 'confirmation', 'maps_url', 'investigation_task', 'task_title',
      'task_status', 'assigned_to_name', 'action_taken', 'boundary'],
    'satellite_model.dart SatelliteZone.fromJson');
    expect(d.zones[0].boundary.type).toBe('MultiPolygon');
    expect(d.zones[0].investigation_task).toBe(true);
  });

  it('history is a list of scenes under data.scenes', async () => {
    const res = await as(owner).get(`/api/v1/satellite/parcels/${parcelId}/history`);
    expect(res.body.data.scenes).toHaveLength(2);
    expectKeys(res.body.data.scenes[0], ['id', 'acquired_on', 'status', 'cloud_pct', 'pixel_size_m',
      'pixel_count', 'ndvi_mean'], 'satellite_model.dart SatelliteScene.fromJson');
  });
});
