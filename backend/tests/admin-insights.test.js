/**
 * Platform oversight for the admin panel (FR10.2, FR10.5, FR10.6, FR10.7).
 *
 * The rule under test more than any aggregate: these span every account, so the
 * role gate is the only thing standing between a manager and every landowner's
 * finances. A landowner-facing report that leaked platform totals would be a
 * far worse bug than a wrong average.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

let admin; let owner; let manager;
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
    [`${role} ins`, `ins-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:  (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

async function receiptId() {
  const res = await request(app).post('/api/v1/attachments')
    .set('Authorization', `Bearer ${manager.token}`)
    .field('kind', 'expense_receipt')
    .attach('file', JPEG, { filename: 'r.jpg', contentType: 'image/jpeg' });
  return res.body.data.attachment.id;
}

beforeAll(async () => {
  await pool.query('SELECT postgis_version()');
  admin = await makeUser('admin');
  owner = await makeUser('landowner');
  manager = await makeUser('manager');

  parcelId = (await as(owner).post('/api/v1/parcels',
    { name: 'Insight plot', coordinates: SQUARE })).body.data.parcel.id;
  await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
});

afterAll(async () => {
  for (const u of [admin, owner, manager]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

describe('the role gate', () => {
  it('is closed to a landowner and to a manager', async () => {
    for (const u of [owner, manager]) {
      for (const path of ['tasks', 'finance', 'activity', 'jobs']) {
        expect((await as(u).get(`/api/v1/admin/insights/${path}`)).status).toBe(403);
      }
    }
  });

  it('requires a token at all', async () => {
    expect((await request(app).get('/api/v1/admin/insights/tasks')).status).toBe(401);
  });
});

describe('task insights (FR10.6)', () => {
  // The insights span every account, and the dev database holds real farms'
  // tasks too, so the recurring-title list (top 10) is read for this run's window.
  let since;
  beforeAll(async () => {
    since = new Date(Date.now() - 5000).toISOString();
    await as(owner).post('/api/v1/tasks',
      { parcelId, title: 'Apply urea', assignedTo: manager.id,
        dueAt: '2020-01-01T00:00:00.000Z' });
    await as(owner).post('/api/v1/tasks',
      { parcelId, title: 'Apply urea', assignedTo: manager.id });
    await as(owner).post('/api/v1/tasks', { parcelId, title: 'Irrigate' });
  });

  it('counts work across every account, not just one landowner’s', async () => {
    const res = await as(admin).get('/api/v1/admin/insights/tasks');
    expect(res.status).toBe(200);

    const d = res.body.data;
    expect(d.total).toBeGreaterThanOrEqual(3);
    expect(d.open).toBeGreaterThanOrEqual(3);
    expect(d.overdue).toBeGreaterThanOrEqual(1);
    // Nothing approved in this fixture, so a rate of 0 is the honest answer.
    expect(typeof d.completionRate === 'number' || d.completionRate === null).toBe(true);
  });

  it('shows which titles recur, with the count behind each', async () => {
    const res = await as(admin).get(`/api/v1/admin/insights/tasks?from=${encodeURIComponent(since)}`);
    expect(res.status).toBe(200);
    const urea = res.body.data.mostDelayed.find((d) => d.title === 'apply urea');

    // Grouped by title because tasks have no type column. The count is what
    // stops a "bottleneck" of one task reading as a pattern.
    expect(urea).toBeDefined();
    expect(urea.total).toBeGreaterThanOrEqual(2);
    // A one-off is excluded rather than presented as a trend.
    expect(res.body.data.mostDelayed.every((d) => d.total > 1)).toBe(true);
  });

  it('breaks work down by what raised it', async () => {
    const res = await as(admin).get('/api/v1/admin/insights/tasks');
    const landowner = res.body.data.bySource.find((s) => s.source === 'landowner');

    // The SRS's whole agentic claim is that the non-human sources should not
    // stay at zero. This is where that becomes visible.
    expect(landowner).toBeDefined();
    expect(landowner.share).toBeGreaterThan(0);
    expect(res.body.data.bySource.reduce((n, s) => n + s.total, 0))
      .toBe(res.body.data.total);
  });
});

describe('financial oversight (FR10.7)', () => {
  beforeAll(async () => {
    await as(owner).post('/api/v1/finance/budgets',
      { parcelId, season: 'Rabi 2026-27', amountPkr: 100000 });

    for (const amount of [8400, 8400, 9000]) {
      await as(manager).post('/api/v1/finance/expenses', {
        parcelId, category: 'fertiliser', amountPkr: amount,
        description: DESCRIPTION, receiptAttachmentId: await receiptId(),
      });
    }
  });

  it('totals spending across every account', async () => {
    const res = await as(admin).get('/api/v1/admin/insights/finance');
    expect(res.status).toBe(200);

    const d = res.body.data;
    expect(d.totalClaims).toBeGreaterThanOrEqual(3);
    expect(d.pendingPkr).toBeGreaterThan(0);
    expect(d.byCategory.some((c) => c.category === 'fertiliser')).toBe(true);
  });

  it('lists budgets under pressure, with whose farm they are', async () => {
    const res = await as(admin).get('/api/v1/admin/insights/finance');
    const budget = res.body.data.budgets.find((b) => b.parcelName === 'Insight plot');

    expect(budget).toBeDefined();
    expect(budget.ownerName).toBeTruthy();
    expect(budget.amountPkr).toBe(100000);
    expect(budget.thresholdPct).toBe(80);
  });

  it('surfaces the duplicate the submission check already flagged', async () => {
    const res = await as(admin).get('/api/v1/admin/insights/finance');
    const flagged = res.body.data.anomalies.filter((a) => a.reason === 'possible duplicate');

    expect(res.body.data.flaggedCount).toBeGreaterThanOrEqual(1);
    expect(flagged.length).toBeGreaterThanOrEqual(1);
    // Named, so an admin can act without opening the account to find out who.
    expect(flagged[0].ownerName).toBeTruthy();
    expect(flagged[0].parcelName).toBe('Insight plot');
  });

  it('does not cry wolf on a category with too little history', async () => {
    const res = await as(admin).get('/api/v1/admin/insights/finance');

    // The outlier rule needs five claims in a category before a mean means
    // anything. An anomaly list that fires constantly trains an admin to scroll
    // past it, which is worse than not having one.
    const outliers = res.body.data.anomalies.filter(
      (a) => a.reason !== 'possible duplicate');
    for (const o of outliers) {
      expect(o.categoryMeanPkr).not.toBeNull();
    }
  });
});

describe('platform activity and job health', () => {
  it('reports what exists across the platform', async () => {
    const res = await as(admin).get('/api/v1/admin/insights/activity');
    expect(res.status).toBe(200);

    const d = res.body.data;
    for (const key of ['parcels', 'total_acres', 'tasks_this_week',
                       'expenses_this_week', 'workers', 'open_risks',
                       'open_weather_alerts', 'active_plans']) {
      expect(d).toHaveProperty(key);
    }
    expect(d.parcels).toBeGreaterThanOrEqual(1);
  });

  it('reports what the scheduler actually did, not what it is configured to do', async () => {
    const res = await as(admin).get('/api/v1/admin/insights/jobs');
    expect(res.status).toBe(200);

    const jobs = res.body.data.jobs;
    expect(jobs.length).toBeGreaterThan(0);

    const escalation = jobs.find((j) => j.name === 'escalate_overdue_tasks');
    expect(escalation).toBeDefined();
    expect(escalation.everyMinutes).toBe(30);

    // Exactly the last recorded run. The dev database is shared with a running
    // API whose scheduler records real runs, so read what it holds.
    const { rows: [last] } = await pool.query(
      `SELECT status, started_at FROM job_runs WHERE job_name = 'escalate_overdue_tasks'
       ORDER BY started_at DESC LIMIT 1`);
    if (last) {
      expect(escalation.status).toBe(last.status);
      expect(new Date(escalation.lastRunAt).getTime()).toBe(new Date(last.started_at).getTime());
      const age = (Date.now() - new Date(last.started_at)) / 60000;
      if (age > 61) expect(escalation.stale).toBe(true);
      if (age < 59) expect(escalation.stale).toBe(false);
    } else {
      expect(escalation.status).toBe('never run');
    }
  });

  it('says "never run" and stale for a job with no recorded run, rather than implying it is healthy', async () => {
    // A dashboard that claims a pipeline is fine without reading anything is
    // decoration. No runs recorded, as on a fresh install.
    const insightsRepo = require('../src/modules/admin/admin.insights.repository');
    const spy = jest.spyOn(insightsRepo, 'jobHealth').mockResolvedValue([]);
    try {
      const res = await as(admin).get('/api/v1/admin/insights/jobs');
      expect(res.status).toBe(200);
      const escalation = res.body.data.jobs.find((j) => j.name === 'escalate_overdue_tasks');
      expect(escalation).toMatchObject({ status: 'never run', lastRunAt: null, stale: true });
    } finally {
      spy.mockRestore();
    }
  });
});
