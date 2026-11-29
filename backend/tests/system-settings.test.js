/**
 * System configuration (M10 FE-3).
 *
 * What must hold: defaults live in code so a missing row never breaks a read;
 * a change needs a reason, is validated against the setting's own rule, is kept
 * in an append-only history and in the audit log; flags really switch their
 * jobs off; and no response ever carries a secret's value.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const settings = require('../src/modules/settings/settings.service');
const jobs = require('../src/jobs');

let admin; let owner;
const TOUCHED = ['budget_alert_default_pct', 'satellite_job_enabled', 'scan_low_confidence_pct'];
let saved = [];

async function makeUser(role) {
  const email = `set-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`;
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`, [`${role} set`, email, role]);
  const u = rows[0];
  return { id: u.id, email: u.email, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get: (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  put: (p, b) => request(app).put(p).set('Authorization', `Bearer ${u.token}`).send(b),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

beforeAll(async () => {
  admin = await makeUser('admin');
  owner = await makeUser('landowner');
  // The dev database may hold an admin's real choices: put them back afterwards.
  saved = (await pool.query('SELECT key, value, updated_by FROM system_settings WHERE key = ANY($1)',
    [TOUCHED])).rows;
  await pool.query('DELETE FROM system_settings WHERE key = ANY($1)', [TOUCHED]);
  settings.invalidate();
});

afterAll(async () => {
  await pool.query('DELETE FROM system_settings WHERE key = ANY($1)', [TOUCHED]);
  for (const s of saved) {
    await pool.query('INSERT INTO system_settings (key, value, updated_by) VALUES ($1,$2,$3)',
      [s.key, JSON.stringify(s.value), s.updated_by]);
  }
  for (const u of [admin, owner]) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  await pool.end();
});

describe('defaults', () => {
  it('a missing row reads as the code default', async () => {
    expect(await settings.get('budget_alert_default_pct')).toBe(80);
    expect(await settings.get('satellite_job_enabled')).toBe(true);
  });

  it('a row holding a value the rule no longer allows reads as the default', async () => {
    await pool.query(`INSERT INTO system_settings (key, value) VALUES ('scan_low_confidence_pct', '"lots"')`);
    settings.invalidate();
    expect(await settings.get('scan_low_confidence_pct')).toBe(60);
    await pool.query(`DELETE FROM system_settings WHERE key = 'scan_low_confidence_pct'`);
    settings.invalidate();
  });

  it('the app reads its threshold from /settings/client', async () => {
    const res = await as(owner).get('/api/v1/settings/client');
    expect(res.status).toBe(200);
    expect(res.body.data).toEqual({ scanLowConfidencePct: 60 });
  });
});

describe('changing a setting', () => {
  it('is admin only', async () => {
    expect((await as(owner).get('/api/v1/admin/settings')).status).toBe(403);
    expect((await as(owner).put('/api/v1/admin/settings/budget_alert_default_pct',
      { value: 50, reason: 'I want it lower' })).status).toBe(403);
  });

  it('needs a reason', async () => {
    const res = await as(admin).put('/api/v1/admin/settings/budget_alert_default_pct', { value: 70 });
    expect(res.status).toBe(422);
    expect(res.body.errors.some((e) => e.field === 'reason')).toBe(true);
  });

  it('refuses a value outside the rule, and an unknown key', async () => {
    const bad = await as(admin).put('/api/v1/admin/settings/budget_alert_default_pct',
      { value: 150, reason: 'Testing the range' });
    expect(bad.status).toBe(422);
    expect(bad.body.errors[0].field).toBe('value');

    const flag = await as(admin).put('/api/v1/admin/settings/satellite_job_enabled',
      { value: 'no', reason: 'Testing the type' });
    expect(flag.status).toBe(422);

    const unknown = await as(admin).put('/api/v1/admin/settings/stripe_secret_key',
      { value: 1, reason: 'Trying to store a key' });
    expect(unknown.status).toBe(404);
  });

  it('saves, keeps the history and writes the audit log', async () => {
    const res = await as(admin).put('/api/v1/admin/settings/budget_alert_default_pct',
      { value: 70, reason: 'Kharif input costs are up' });
    expect(res.status).toBe(200);
    expect(res.body.data.setting).toEqual(expect.objectContaining({ value: 70, isDefault: false }));
    expect(await settings.get('budget_alert_default_pct')).toBe(70);

    const { rows: h } = await pool.query(
      `SELECT old_value, new_value, reason FROM system_settings_history
       WHERE key = 'budget_alert_default_pct' AND changed_by = $1`, [admin.id]);
    expect(h).toEqual([{ old_value: null, new_value: 70, reason: 'Kharif input costs are up' }]);

    const { rows: a } = await pool.query(
      `SELECT reason, detail FROM admin_audit_log WHERE action = 'setting.update' AND admin_id = $1`, [admin.id]);
    expect(a[0].reason).toBe('Kharif input costs are up');
    expect(a[0].detail).toEqual({ key: 'budget_alert_default_pct', from: 80, to: 70 });
  });

  it('the history cannot be rewritten, even in SQL', async () => {
    await expect(pool.query(
      `UPDATE system_settings_history SET reason = 'edited' WHERE changed_by = $1`, [admin.id]))
      .rejects.toThrow(/append-only/);
  });

  it('a budget set without a threshold takes the new default', async () => {
    const square = [
      { lat: 31.50, lng: 74.30 }, { lat: 31.50, lng: 74.302 },
      { lat: 31.502, lng: 74.302 }, { lat: 31.502, lng: 74.30 },
    ];
    const p = await as(owner).post('/api/v1/parcels', { name: 'Settings plot', coordinates: square });
    const res = await as(owner).post('/api/v1/finance/budgets',
      { parcelId: p.body.data.parcel.id, season: 'Kharif 2026', amountPkr: 100000 });
    expect(res.status).toBe(201);
    expect(res.body.data.budget.alert_threshold_pct).toBe(70);
  });
});

describe('flags switch their jobs off', () => {
  it('a switched-off job records a skipped run instead of running', async () => {
    await as(admin).put('/api/v1/admin/settings/satellite_job_enabled',
      { value: false, reason: 'Earth Search quota exhausted this week' });
    const detail = await jobs.runJob('poll_satellite');
    expect(detail).toEqual({ skipped: 'switched off by an admin', flag: 'satellite_job_enabled' });
    // This is the dev database: leave no run behind that would make the real job
    // look up to date and skip its next catch-up.
    await pool.query(
      `DELETE FROM job_runs WHERE job_name = 'poll_satellite' AND detail->>'flag' = 'satellite_job_enabled'`);

    const health = await as(admin).get('/api/v1/admin/insights/jobs');
    const sat = health.body.data.jobs.find((j) => j.name === 'poll_satellite');
    expect(sat.switchedOff).toBe(true);
  });
});

describe('integrations', () => {
  it('reports status per integration and never a secret value', async () => {
    const res = await as(admin).get('/api/v1/admin/settings/integrations');
    expect(res.status).toBe(200);
    const keys = res.body.data.integrations.map((i) => i.key);
    expect(keys).toEqual(['fcm', 'open_meteo', 'earth_search', 's3', 'assistant_service', 'smtp']);
    for (const i of res.body.data.integrations) {
      expect(['ok', 'failed', 'missing', 'not_used']).toContain(i.status);
    }
    // In the test run Open-Meteo points at a closed port: a failed live check, said plainly.
    expect(res.body.data.integrations.find((i) => i.key === 'open_meteo').status).toBe('failed');

    const text = JSON.stringify(res.body);
    const secrets = ['SMTP_PASS', 'FIREBASE_SERVICE_ACCOUNT', 'SATELLITE_SERVICE_TOKEN',
      'AWS_SECRET_ACCESS_KEY', 'JWT_ACCESS_SECRET', 'PII_ENCRYPTION_KEY', 'SAFEPAY_SECRET_KEY'];
    for (const name of secrets) {
      const value = process.env[name];
      if (value && value.length >= 6) expect(text).not.toContain(value);
    }
  }, 30000);
});
