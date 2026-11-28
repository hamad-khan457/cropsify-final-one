/**
 * The Risk Log, the dashboard and the morning briefing.
 *
 * The Risk Log is the ledger the product's agentic claim rests on, so the tests
 * that matter most here are the ones proving it cannot be pruned and cannot be
 * rewritten. The briefing's tests check that every line states a number somebody
 * could go and verify — a briefing that guesses is worse than no briefing.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const riskService = require('../src/modules/risks/risk.service');
const dashboard = require('../src/modules/dashboard/dashboard.service');
const briefingJobs = require('../src/jobs/briefing.jobs');
const weatherJobs = require('../src/jobs/weather.jobs');

let owner; let manager; let stranger; let workerUser;
let parcelId;

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(32, 1)]);
const DESCRIPTION = 'Two bags of DAP and three of urea for the Rabi sowing on the east block';

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} d`, `dash-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, role: u.role, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:  (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  patch:(p, b) => request(app).patch(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

const dayFromNow = (n) => {
  const d = new Date();
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};

const logRisk = (over = {}) => riskService.record({
  parcelId, source: 'weather', riskType: 'heavy_rain', severity: 'critical',
  headline: 'Heavy rain expected — 60 mm',
  detail: 'Forecast: heavy intensity rain.',
  details: { forecastDate: dayFromNow(1) },
  actionTaken: 'Alert raised and both parties notified.',
  ...over,
});

beforeAll(async () => {
  await pool.query('SELECT postgis_version()');
  owner = await makeUser('landowner');
  stranger = await makeUser('landowner');
  manager = await makeUser('manager');
  workerUser = await makeUser('worker');

  const p = await as(owner).post('/api/v1/parcels', { name: 'Dash plot', coordinates: SQUARE });
  parcelId = p.body.data.parcel.id;
  await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
});

afterAll(async () => {
  for (const u of [owner, stranger, manager, workerUser]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

beforeEach(async () => {
  for (const table of ['risk_log', 'tasks', 'expenses', 'budgets', 'weather_alerts',
                       'weather_forecasts', 'weather_observations', 'workers']) {
    await pool.query(`DELETE FROM ${table} WHERE parcel_id = $1`, [parcelId]);
  }
  await pool.query('DELETE FROM daily_briefings WHERE user_id = ANY($1)',
                   [[owner.id, stranger.id]]);
  await pool.query('DELETE FROM notifications WHERE user_id = ANY($1)',
                   [[owner.id, manager.id, stranger.id]]);
});

describe('the Risk Log', () => {
  it('records what was found and what the system did about it', async () => {
    const entry = await logRisk();
    expect(entry).not.toBeNull();

    const res = await as(owner).get(`/api/v1/risks?parcelId=${parcelId}`);
    expect(res.status).toBe(200);

    const risk = res.body.data.risks[0];
    expect(risk.source).toBe('weather');
    expect(risk.status).toBe('open');
    // BO-10: the log is only worth keeping because this is usually not empty.
    expect(risk.action_taken).toMatch(/Alert raised/);
    expect(risk.details.forecastDate).toBe(dayFromNow(1));
  });

  it('will not log the same detection twice', async () => {
    const key = `weather:heavy_rain:${dayFromNow(1)}`;
    expect(await logRisk({ dedupeKey: key })).not.toBeNull();
    // An agent that re-detects the same anomaly has not found anything new.
    expect(await logRisk({ dedupeKey: key })).toBeNull();

    const res = await as(owner).get(`/api/v1/risks?parcelId=${parcelId}`);
    expect(res.body.data.risks).toHaveLength(1);
  });

  it('files the risk and raises the work for it in one step', async () => {
    const entry = await riskService.recordAndAssign(
      { parcelId, source: 'satellite', riskType: 'stressed_zone', severity: 'critical',
        headline: 'Stressed crop zone detected', detail: 'NDVI 0.42 over 1.2 ha.',
        details: { ndvi: 0.42, hectares: 1.2 } },
      { taskTitle: 'Investigate stressed zone', taskInstructions: 'Walk the zone and photograph it.' },
    );

    // ER10 / ER33: detect, decide, assign, log — with no landowner in the loop.
    expect(entry.task_id).not.toBeNull();
    expect(entry.assigned_to).toBe(manager.id);
    expect(entry.status).toBe('assigned');

    const task = await as(manager).get(`/api/v1/tasks/${entry.task_id}`);
    expect(task.status).toBe(200);
    expect(task.body.data.task.source).toBe('satellite');
    expect(task.body.data.task.priority).toBe('high');
  });

  it('closes an entry with a note, and only once', async () => {
    const entry = await logRisk();

    const noNote = await as(manager).post(`/api/v1/risks/${entry.id}/resolve`, {});
    expect(noNote.status).toBe(422);

    const resolved = await as(manager).post(`/api/v1/risks/${entry.id}/resolve`,
      { note: 'Drains cleared, no standing water after the rain' });
    expect(resolved.status).toBe(200);
    expect(resolved.body.data.risk.status).toBe('resolved');
    expect(resolved.body.data.risk.resolved_by).toBe(manager.id);
    expect(resolved.body.data.risk.resolved_at).not.toBeNull();

    expect((await as(manager).post(`/api/v1/risks/${entry.id}/resolve`,
      { note: 'again' })).status).toBe(422);
  });

  it('keeps a closed entry readable forever', async () => {
    const entry = await logRisk();
    await as(manager).post(`/api/v1/risks/${entry.id}/resolve`, { note: 'Handled on the day' });

    // FR3.5: persistent, and not removable by users.
    const res = await as(owner).get(`/api/v1/risks/${entry.id}`);
    expect(res.status).toBe(200);
    expect(res.body.data.risk.headline).toMatch(/Heavy rain/);
    expect(res.body.data.risk.resolution_note).toMatch(/Handled/);
  });

  it('exposes no way to delete or rewrite a detection', async () => {
    const entry = await logRisk();

    // FR3.5 makes the log permanent. If either of these ever returns 2xx,
    // something has added a route that must not exist.
    expect((await request(app).delete(`/api/v1/risks/${entry.id}`)
      .set('Authorization', `Bearer ${owner.token}`)).status).toBe(404);
    expect((await as(owner).patch(`/api/v1/risks/${entry.id}`,
      { headline: 'nothing happened' })).status).toBe(404);

    const { rows } = await pool.query('SELECT headline FROM risk_log WHERE id = $1', [entry.id]);
    expect(rows[0].headline).toMatch(/Heavy rain/);
  });

  it('shows a stranger nothing', async () => {
    await logRisk();
    expect((await as(stranger).get('/api/v1/risks')).body.data.risks).toHaveLength(0);
    expect((await as(stranger).get(`/api/v1/risks?parcelId=${parcelId}`)).status).toBe(404);
  });

  it('is filled by the weather poller', async () => {
    const provider = {
      isConfigured: () => true,
      fetchForPoint: async () => ({
        current: { observedAt: new Date(), tempC: 24, condition: 'rain', raw: {} },
        forecast: [{ forecastDate: dayFromNow(1), minC: 18, maxC: 28, humidityPct: 80,
                     windKmh: 12, rainMm: 60, rainProbabilityPct: 90,
                     condition: 'heavy rain', conditionCode: 'Rain', raw: {} }],
      }),
    };
    await weatherJobs.pollWeather({ parcelIds: [parcelId], provider });

    const res = await as(owner).get(`/api/v1/risks?parcelId=${parcelId}&source=weather`);
    expect(res.body.data.risks.length).toBeGreaterThan(0);
    expect(res.body.data.risks[0].risk_type).toBe('heavy_rain');

    // Re-polling must not log the same storm again.
    await weatherJobs.pollWeather({ parcelIds: [parcelId], provider });
    const after = await as(owner).get(`/api/v1/risks?parcelId=${parcelId}&source=weather`);
    expect(after.body.data.risks).toHaveLength(res.body.data.risks.length);
  });
});

describe('GET /dashboard', () => {
  it('counts an empty farm as empty rather than failing', async () => {
    const res = await as(stranger).get('/api/v1/dashboard');
    expect(res.status).toBe(200);
    expect(res.body.data.parcels.count).toBe(0);
    expect(res.body.data.tasks.pending).toBe(0);
    expect(res.body.data.finance.utilisationPct).toBeNull();
  });

  it('counts parcels, tasks, money and risks across the farm', async () => {
    await as(owner).post('/api/v1/tasks',
      { parcelId, title: 'Overdue job', assignedTo: manager.id,
        dueAt: '2020-01-01T00:00:00.000Z' });
    await as(owner).post('/api/v1/tasks', { parcelId, title: 'Open job', assignedTo: manager.id });
    await logRisk();

    await as(owner).post('/api/v1/finance/budgets',
      { parcelId, season: 'Rabi 2026-27', amountPkr: 100000 });
    const receipt = await request(app).post('/api/v1/attachments')
      .set('Authorization', `Bearer ${manager.token}`)
      .field('kind', 'expense_receipt')
      .attach('file', JPEG, { filename: 'r.jpg', contentType: 'image/jpeg' });
    await as(manager).post('/api/v1/finance/expenses',
      { parcelId, category: 'fertiliser', amountPkr: 8400, description: DESCRIPTION,
        receiptAttachmentId: receipt.body.data.attachment.id });

    const res = await as(owner).get('/api/v1/dashboard');
    expect(res.status).toBe(200);

    const d = res.body.data;
    expect(d.parcels.count).toBe(1);
    expect(d.parcels.totalAcres).toBeGreaterThan(0);
    expect(d.tasks.pending).toBe(2);
    expect(d.tasks.overdue).toBe(1);
    expect(d.alerts.risks).toBe(1);
    expect(d.alerts.critical).toBe(1);
    expect(d.finance.pendingExpenses).toBe(1);
    expect(d.finance.pendingAmountPkr).toBe(8400);
    expect(d.finance.allocatedPkr).toBe(100000);
    // Nothing approved yet, so nothing is spent.
    expect(d.finance.utilisationPct).toBe(0);
  });

  it('says "no budget set" rather than 0% when none is allocated', async () => {
    // A bar cannot show both, and reporting 0% would read as "nothing spent".
    const res = await as(owner).get('/api/v1/dashboard');
    expect(res.body.data.finance.allocatedPkr).toBe(0);
    expect(res.body.data.finance.utilisationPct).toBeNull();
  });

  it('gives a manager the same screen, narrowed to their own farms', async () => {
    await as(owner).post('/api/v1/tasks', { parcelId, title: 'Shared', assignedTo: manager.id });

    expect((await as(manager).get('/api/v1/dashboard')).body.data.tasks.pending).toBe(1);
    expect((await as(stranger).get('/api/v1/dashboard')).body.data.tasks.pending).toBe(0);
  });

  it('rejects a parcel the caller cannot reach', async () => {
    expect((await as(stranger).get(`/api/v1/dashboard?parcelId=${parcelId}`)).status).toBe(404);
  });

  it('requires a token', async () => {
    expect((await request(app).get('/api/v1/dashboard')).status).toBe(401);
  });
});

describe('the morning briefing', () => {
  /** A dashboard shape with everything quiet, to vary one thing at a time. */
  const quiet = {
    parcels: { count: 2, totalAcres: 30 },
    tasks: { pending: 0, overdue: 0, awaitingReview: 0 },
    finance: { pendingExpenses: 0, pendingAmountPkr: 0, allocatedPkr: 100000,
               spentPkr: 0, utilisationPct: 0 },
    alerts: { weather: 0, risks: 0, critical: 0 },
    workers: { registered: 0, presentToday: 0 },
    calendar: { next: null, dueThisWeek: 0 },
    unread: { notifications: 0, messages: 0 },
  };

  it('says so plainly when nothing needs attention', () => {
    const b = dashboard.composeBriefing(quiet);
    expect(b.needsAttention).toBe(false);
    expect(b.headline).toMatch(/running normally|Nothing to report/);
  });

  it('leads with what is urgent and counts it in the headline', () => {
    const b = dashboard.composeBriefing({
      ...quiet,
      tasks: { pending: 3, overdue: 2, awaitingReview: 1 },
      alerts: { weather: 1, risks: 1, critical: 1 },
    });
    expect(b.needsAttention).toBe(true);
    expect(b.headline).toMatch(/need your attention/);
    expect(b.lines[0].tone).toBe('urgent');
    expect(b.lines.some((l) => /high-severity risk/.test(l.text))).toBe(true);
    expect(b.lines.some((l) => /2 tasks are overdue/.test(l.text))).toBe(true);
  });

  it('states figures a landowner could go and check', () => {
    const b = dashboard.composeBriefing({
      ...quiet,
      finance: { pendingExpenses: 2, pendingAmountPkr: 14000, allocatedPkr: 100000,
                 spentPkr: 85000, utilisationPct: 85 },
      workers: { registered: 8, presentToday: 6 },
    });
    expect(b.lines.some((l) => l.text.includes('PKR 14,000'))).toBe(true);
    expect(b.lines.some((l) => /85% used/.test(l.text))).toBe(true);
    expect(b.lines.some((l) => /6 of 8 workers/.test(l.text))).toBe(true);
  });

  it('gets its singulars and plurals right', () => {
    const one = dashboard.composeBriefing({
      ...quiet, tasks: { pending: 1, overdue: 1, awaitingReview: 1 },
    });
    expect(one.lines.some((l) => l.text === '1 task is overdue.')).toBe(true);
    expect(one.lines.some((l) => l.text === '1 task waiting for your review.')).toBe(true);
  });

  it('claims nothing about crop health, because nothing measures it yet', () => {
    // FR1.18 names satellite health first, and module 8.3 is not built —
    // parcels.ndvi_score is written by nothing. A line here would be fabricated.
    const b = dashboard.composeBriefing({ ...quiet, tasks: { pending: 2, overdue: 1, awaitingReview: 0 } });
    expect(b.lines.some((l) => l.kind === 'satellite')).toBe(false);
    expect(JSON.stringify(b)).not.toMatch(/ndvi|crop health/i);
  });

  it('composes live over the API', async () => {
    await as(owner).post('/api/v1/tasks',
      { parcelId, title: 'Late', assignedTo: manager.id, dueAt: '2020-01-01T00:00:00.000Z' });

    const res = await as(owner).get('/api/v1/dashboard/briefing');
    expect(res.status).toBe(200);
    expect(res.body.data.needsAttention).toBe(true);
    expect(res.body.data.overview.tasks.overdue).toBe(1);
    expect(res.body.data.generatedAt).toBeTruthy();
  });
});

describe('the 07:00 briefing job', () => {
  // 07:00 PKT = 02:00 UTC.
  const sevenAm = new Date(Date.UTC(2026, 3, 2, 2, 0));

  it('sends once a day and does not send twice', async () => {
    await logRisk();

    const first = await briefingJobs.sendDailyBriefings({ now: sevenAm });
    expect(first.sent).toBeGreaterThan(0);

    const feed = await as(owner).get('/api/v1/notifications?unreadOnly=true');
    expect(feed.body.data.notifications.some((n) => n.type === 'daily_briefing')).toBe(true);

    // A retry after a partial run must not send anybody a second briefing.
    const second = await briefingJobs.sendDailyBriefings({ now: sevenAm });
    expect(second.sent).toBe(0);
    expect(second.skipped).toBeGreaterThan(0);
  });

  it('waits for the hour rather than sending at midnight', async () => {
    // 23:00 PKT = 18:00 UTC.
    const res = await briefingJobs.sendDailyBriefings({ now: new Date(Date.UTC(2026, 3, 2, 18, 0)) });
    expect(res.sent).toBe(0);
    expect(res.skipped).toBe('not 7am local');
  });

  it('stores what was sent, so today’s briefing stays what it said', async () => {
    await briefingJobs.sendDailyBriefings({ now: sevenAm });

    const res = await as(owner).get('/api/v1/dashboard/briefings');
    expect(res.status).toBe(200);
    expect(res.body.data.briefings).toHaveLength(1);
    expect(res.body.data.briefings[0].payload.headline).toBeTruthy();
    // A DATE, so it must come back as a calendar date, not a shifted timestamp.
    expect(res.body.data.briefings[0].briefing_date).toMatch(/^\d{4}-\d{2}-\d{2}$/);
  });

  it('shows one landowner nothing of another’s briefings', async () => {
    await briefingJobs.sendDailyBriefings({ now: sevenAm });
    const mine = await as(owner).get('/api/v1/dashboard/briefings');
    const theirs = await as(stranger).get('/api/v1/dashboard/briefings');
    expect(mine.body.data.briefings[0].user_id).toBe(owner.id);
    expect(theirs.body.data.briefings.every((b) => b.user_id === stranger.id)).toBe(true);
  });
});

describe('satellite health in the morning briefing (M9 FE-2)', () => {
  const quiet = {
    parcels: { count: 2, totalAcres: 10 },
    tasks: { pending: 0, overdue: 0, awaitingReview: 0 },
    finance: { pendingExpenses: 0, pendingAmountPkr: 0, allocatedPkr: 0, spentPkr: 0, utilisationPct: null },
    alerts: { weather: 0, risks: 0, critical: 0 },
    workers: { registered: 0, presentToday: 0 },
    calendar: { next: null, dueThisWeek: 0 },
    unread: { notifications: 0, messages: 0 },
  };
  const sat = (over) => ({ measured: 2, healthy: 1, moderate: 0, stressed: 1,
                           worst: { name: 'North field', ndvi: 0.312, band: 'stressed' }, newestAgeDays: 3, ...over });

  it('leads with a stressed parcel, as urgent, naming it and its NDVI', () => {
    const b = dashboard.composeBriefing(quiet, { satellite: sat() });
    expect(b.lines[0]).toEqual({ kind: 'satellite', tone: 'urgent',
                                 text: 'Satellite: 1 parcel stressed (lowest North field, NDVI 0.31).' });
    expect(b.needsAttention).toBe(true);
  });

  it('says all is healthy, and how old the reading is once it is over a week', () => {
    const b = dashboard.composeBriefing(quiet, { satellite: sat({ stressed: 0, healthy: 2, newestAgeDays: 9,
      worst: { name: 'North field', ndvi: 0.71, band: 'healthy' } }) });
    expect(b.lines[0].text).toBe('Satellite: all 2 measured parcels are healthy. Latest clear pass 9 days ago.');
    expect(b.lines[0].tone).toBe('neutral');
  });

  it('says nothing about crop health when no parcel has been measured', () => {
    const b = dashboard.composeBriefing(quiet, { satellite: null });
    expect(b.lines.some((l) => l.kind === 'satellite')).toBe(false);
  });
});
