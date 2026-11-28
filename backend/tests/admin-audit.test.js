/**
 * Admin audit log (NFR-S5).
 *
 * What must hold: every admin action that changes someone else's account or the
 * platform's money rules leaves a row, the row names the admin from the verified
 * token, only an admin can read the trail, and nobody — not even a direct SQL
 * session — can edit or delete it.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

let admin; let owner; let manager;

async function makeUser(role) {
  const email = `audit-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`;
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} audit`, email, role],
  );
  const u = rows[0];
  return { id: u.id, email: u.email, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:   (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post:  (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  put:   (p, b) => request(app).put(p).set('Authorization', `Bearer ${u.token}`).send(b),
  patch: (p, b) => request(app).patch(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

async function rowsFor(targetId) {
  const { rows } = await pool.query(
    'SELECT * FROM admin_audit_log WHERE target_id = $1 ORDER BY id', [targetId]);
  return rows;
}

beforeAll(async () => {
  await pool.query('SELECT 1 FROM admin_audit_log LIMIT 1');
  admin = await makeUser('admin');
  owner = await makeUser('landowner');
  manager = await makeUser('manager');
});

afterAll(async () => {
  // Audit rows stay: the table refuses DELETE, and they hold no foreign key
  // that would stop the users going.
  for (const u of [admin, owner, manager]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

describe('who can read the trail', () => {
  it('is closed to a landowner and a manager', async () => {
    for (const u of [owner, manager]) {
      expect((await as(u).get('/api/v1/admin/audit')).status).toBe(403);
    }
  });

  it('requires a token at all', async () => {
    expect((await request(app).get('/api/v1/admin/audit')).status).toBe(401);
  });

  it('rejects an unknown action filter', async () => {
    const res = await as(admin).get('/api/v1/admin/audit?action=user.delete');
    expect(res.status).toBe(422);
    expect(res.body.errors.some((e) => e.field === 'action')).toBe(true);
  });
});

describe('plan grants are recorded', () => {
  it('writes plan.grant and plan.revoke, naming the admin from the token', async () => {
    expect((await as(admin).put(`/api/v1/admin/users/${owner.id}/plan`, { pro: true })).status).toBe(200);
    expect((await as(admin).put(`/api/v1/admin/users/${owner.id}/plan`, { pro: false })).status).toBe(200);

    const rows = await rowsFor(owner.id);
    expect(rows.map((r) => r.action)).toEqual(['plan.grant', 'plan.revoke']);
    expect(rows[0].admin_id).toBe(admin.id);
    expect(rows[0].admin_email).toBe(admin.email);
    expect(rows[0].target_type).toBe('user');
  });

  it('leaves no entry when the grant itself is refused', async () => {
    // Managers have no plan, so billing refuses this with 422.
    const res = await as(admin).put(`/api/v1/admin/users/${manager.id}/plan`, { pro: true });
    expect(res.status).toBe(422);
    expect(await rowsFor(manager.id)).toHaveLength(0);
  });

  it('shows up in GET /admin/audit, filtered by target', async () => {
    const res = await as(admin).get(`/api/v1/admin/audit?targetId=${owner.id}`);
    expect(res.status).toBe(200);
    expect(res.body.data.entries.map((e) => e.action)).toEqual(['plan.revoke', 'plan.grant']);
    expect(res.body.data.entries[0].target_email).toBe(owner.email);
    expect(res.body.data.pagination.total).toBe(2);
  });
});

describe('salary scale publishes are recorded', () => {
  it('writes salary_scale.publish with the note as the reason and the bands', async () => {
    const bands = [
      { min_acres: 0, max_acres: 10, monthly_salary_pkr: 30000 },
      { min_acres: 10, max_acres: null, monthly_salary_pkr: 45000 },
    ];
    const res = await as(admin).post('/api/v1/admin/manager-salary-scale',
      { bands, note: 'Audit test scale' });
    expect(res.status).toBe(201);

    const { rows } = await pool.query(
      `SELECT * FROM admin_audit_log
       WHERE action = 'salary_scale.publish' AND admin_id = $1`, [admin.id]);
    expect(rows).toHaveLength(1);
    expect(rows[0].reason).toBe('Audit test scale');
    expect(rows[0].detail.scaleId).toBe(res.body.data.scale.id);
    expect(rows[0].detail.bands).toHaveLength(2);
  });
});

describe('suspending and reactivating (FR10.7)', () => {
  const mailer = require('../src/utils/email.utils');
  let sent;
  beforeEach(() => { sent = jest.spyOn(mailer, 'sendAccountStatusEmail').mockResolvedValue(); });
  afterEach(() => jest.restoreAllMocks());

  const statusOf = async (id) =>
    (await pool.query('SELECT is_active FROM users WHERE id = $1', [id])).rows[0].is_active;

  it('refuses a change with no reason, and changes nothing', async () => {
    const res = await as(admin).patch(`/api/v1/admin/users/${manager.id}/status`, { isActive: false });
    expect(res.status).toBe(422);
    expect(res.body.errors.some((e) => e.field === 'reason')).toBe(true);
    expect(await statusOf(manager.id)).toBe(true);
    expect(sent).not.toHaveBeenCalled();
  });

  it('refuses a reason too short to mean anything', async () => {
    const res = await as(admin).patch(`/api/v1/admin/users/${manager.id}/status`,
      { isActive: false, reason: 'no' });
    expect(res.status).toBe(422);
    expect(await statusOf(manager.id)).toBe(true);
  });

  it('deactivates with a reason: audited, sessions revoked, user emailed', async () => {
    const { randomUUID } = require('crypto');
    await pool.query(
      `INSERT INTO refresh_tokens (user_id, token_hash, expires_at, session_id)
       VALUES ($1, $2, NOW() + INTERVAL '1 day', $3)`,
      [manager.id, `audit-${randomUUID()}`, randomUUID()],
    );

    const reason = 'Repeated fake expense receipts reported by the landowner';
    const res = await as(admin).patch(`/api/v1/admin/users/${manager.id}/status`,
      { isActive: false, reason });
    expect(res.status).toBe(200);
    expect(res.body.data.user.is_active).toBe(false);
    expect(await statusOf(manager.id)).toBe(false);

    const rows = await rowsFor(manager.id);
    expect(rows.map((r) => r.action)).toEqual(['user.deactivate']);
    expect(rows[0].reason).toBe(reason);
    expect(rows[0].admin_id).toBe(admin.id);

    const live = await pool.query(
      'SELECT COUNT(*)::int AS n FROM refresh_tokens WHERE user_id = $1 AND is_revoked = FALSE',
      [manager.id]);
    expect(live.rows[0].n).toBe(0);

    expect(sent).toHaveBeenCalledWith(manager.email,
      expect.objectContaining({ isActive: false, reason }));
  });

  it('shows the reason on the user detail', async () => {
    const res = await as(admin).get(`/api/v1/admin/users/${manager.id}`);
    expect(res.body.data.user.status_reason).toMatch(/fake expense receipts/);
    expect(res.body.data.user.status_changed_by).toBe(admin.email);
  });

  it('reactivates with a reason too', async () => {
    const res = await as(admin).patch(`/api/v1/admin/users/${manager.id}/status`,
      { isActive: true, reason: 'Landowner withdrew the complaint' });
    expect(res.status).toBe(200);
    expect(await statusOf(manager.id)).toBe(true);
    expect((await rowsFor(manager.id)).map((r) => r.action))
      .toEqual(['user.deactivate', 'user.activate']);
    expect(sent).toHaveBeenCalledWith(manager.email, expect.objectContaining({ isActive: true }));
  });

  it('still suspends when the email cannot be sent', async () => {
    sent.mockRejectedValue(new Error('SMTP down'));
    const res = await as(admin).patch(`/api/v1/admin/users/${manager.id}/status`,
      { isActive: false, reason: 'Testing with the mail server down' });
    expect(res.status).toBe(200);
    expect(await statusOf(manager.id)).toBe(false);
  });

  it('will not let an admin change their own status', async () => {
    const res = await as(admin).patch(`/api/v1/admin/users/${admin.id}/status`,
      { isActive: false, reason: 'Trying to lock myself out' });
    expect(res.status).toBe(400);
    expect(await rowsFor(admin.id)).toHaveLength(0);
  });

  it('escapes the reason in the email', () => {
    const { html } = mailer.buildAccountStatusEmail(
      { name: 'Asif Khalil', isActive: false, reason: '<script>x</script>' });
    expect(html).not.toContain('<script>');
    expect(html).toContain('&lt;script&gt;');
  });
});

describe('tamper-proofing', () => {
  it('refuses UPDATE and DELETE even from a direct SQL session', async () => {
    const [row] = await rowsFor(owner.id);
    await expect(pool.query(
      "UPDATE admin_audit_log SET reason = 'edited' WHERE id = $1", [row.id]))
      .rejects.toThrow(/append-only/);
    await expect(pool.query('DELETE FROM admin_audit_log WHERE id = $1', [row.id]))
      .rejects.toThrow(/append-only/);
    expect(await rowsFor(owner.id)).toHaveLength(2);
  });
});

describe('bulk actions and account recovery (M10 FE-1)', () => {
  const mailer = require('../src/utils/email.utils');
  const auth = require('../src/modules/auth/auth.service');
  let others;
  beforeAll(async () => { others = [await makeUser('landowner'), await makeUser('manager')]; });
  beforeEach(() => {
    jest.spyOn(mailer, 'sendAccountStatusEmail').mockResolvedValue();
    jest.spyOn(auth, 'forgotPassword').mockResolvedValue({});
    jest.spyOn(auth, 'forgotPasswordOtp').mockResolvedValue({});
  });
  afterEach(() => jest.restoreAllMocks());
  afterAll(async () => {
    for (const u of others) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  });

  it('suspends several accounts with one reason, one audit row each, and reports what it could not do', async () => {
    const ids = [...others.map((u) => u.id), admin.id, '00000000-0000-4000-8000-000000000000'];
    const res = await as(admin).post('/api/v1/admin/users/bulk-status',
      { userIds: ids, isActive: false, reason: 'Spam accounts found in review' });
    expect(res.status).toBe(200);
    expect(res.body.data).toMatchObject({ changed: 2, failed: 2 });
    const failed = res.body.data.results.filter((r) => !r.ok).map((r) => r.id);
    expect(failed).toEqual([admin.id, '00000000-0000-4000-8000-000000000000']);
    for (const u of others) {
      const rows = await rowsFor(u.id);
      expect(rows[rows.length - 1]).toMatchObject({ action: 'user.deactivate', reason: 'Spam accounts found in review' });
    }
    // Reactivate them for the next test.
    await as(admin).post('/api/v1/admin/users/bulk-status',
      { userIds: others.map((u) => u.id), isActive: true, reason: 'Review finished, restored' });
  });

  it('refuses a bulk call that is empty, too big or has no reason', async () => {
    expect((await as(admin).post('/api/v1/admin/users/bulk-status',
      { userIds: [], isActive: false, reason: 'Some reason here' })).status).toBe(422);
    expect((await as(admin).post('/api/v1/admin/users/bulk-status',
      { userIds: [others[0].id], isActive: false, reason: '' })).status).toBe(422);
    expect((await as(owner).post('/api/v1/admin/users/bulk-status',
      { userIds: [others[0].id], isActive: false, reason: 'Some reason here' })).status).toBe(403);
  });

  it('sends a reset link or code to the account\'s own email, and logs it', async () => {
    const link = await as(admin).post(`/api/v1/admin/users/${others[0].id}/recovery`,
      { method: 'reset_link', reason: 'User called the helpline' });
    expect(link.status).toBe(200);
    expect(auth.forgotPassword).toHaveBeenCalledWith(others[0].email);

    const code = await as(admin).post(`/api/v1/admin/users/${others[0].id}/recovery`,
      { method: 'reset_code', reason: 'User asked for a code instead' });
    expect(code.status).toBe(200);
    expect(auth.forgotPasswordOtp).toHaveBeenCalledWith(others[0].email);

    const rows = (await rowsFor(others[0].id)).filter((r) => r.action === 'user.recovery');
    expect(rows.map((r) => r.detail.method)).toEqual(['reset_link', 'reset_code']);
  });

  it('will not reset a suspended account', async () => {
    await pool.query('UPDATE users SET is_active = FALSE WHERE id = $1', [others[1].id]);
    const res = await as(admin).post(`/api/v1/admin/users/${others[1].id}/recovery`,
      { method: 'reset_link', reason: 'User called the helpline' });
    expect(res.status).toBe(409);
    expect(auth.forgotPassword).not.toHaveBeenCalled();
    await pool.query('UPDATE users SET is_active = TRUE WHERE id = $1', [others[1].id]);
  });
});
