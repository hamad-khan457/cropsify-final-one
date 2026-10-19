/**
 * CNIC encrypted at rest (NFR-S3), against the real database.
 *
 * What must hold: the database never holds a CNIC in plaintext, the owner still
 * sees their own CNIC, a CNIC cannot be registered twice even though ciphertext
 * never repeats, an admin can still find a user by CNIC (FR10.6), and rows from
 * before the change are converted exactly once.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const authRepo = require('../src/modules/auth/auth.repository');
const { encryptLegacyCnic } = require('../src/config/encrypt-pii');
const { cnicHash } = require('../src/utils/pii.utils');

const tag = `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
const digits = () => String(Math.floor(1e12 + Math.random() * 9e12));
const fmt = (d) => `${d.slice(0, 5)}-${d.slice(5, 12)}-${d.slice(12)}`;

let admin;
const created = [];

async function newUser(cnic, role = 'landowner') {
  const user = await authRepo.createUser({
    fullName: `CNIC ${role}`, email: `cnic-${role}-${tag}-${created.length}@example.test`,
    phone: null, cnic, passwordHash: 'x', role,
  });
  created.push(user.id);
  return user;
}

beforeAll(async () => {
  await pool.query('SELECT cnic_hash FROM users LIMIT 1');
  const u = await newUser(null, 'admin');
  admin = { ...u, token: signAccessToken({ sub: u.id, role: 'admin', email: u.email }) };
});

afterAll(async () => {
  await pool.query('DELETE FROM users WHERE id = ANY($1)', [created]);
  await pool.query("DELETE FROM pending_registrations WHERE email LIKE $1", [`%${tag}%`]);
  await pool.end();
});

test('a registered CNIC is ciphertext in the table and plaintext to its owner', async () => {
  const cnic = fmt(digits());
  const user = await newUser(cnic);
  expect(user.cnic).toBe(cnic);

  const { rows } = await pool.query('SELECT cnic, cnic_hash FROM users WHERE id = $1', [user.id]);
  expect(rows[0].cnic.startsWith('v1:')).toBe(true);
  expect(rows[0].cnic).not.toContain(cnic.slice(6, 13));
  expect(rows[0].cnic_hash).toBe(cnicHash(cnic));

  const token = signAccessToken({ sub: user.id, role: 'landowner', email: user.email });
  const res = await request(app).get('/api/v1/users/me').set('Authorization', `Bearer ${token}`);
  expect(res.status).toBe(200);
  expect(JSON.stringify(res.body)).toContain(cnic);
  expect(JSON.stringify(res.body)).not.toContain('v1:');
});

test('the same CNIC cannot be registered twice, with or without dashes', async () => {
  const d = digits();
  await newUser(fmt(d));
  expect(await authRepo.findUserByCnic(d)).not.toBeNull();
  await expect(newUser(d)).rejects.toMatchObject({ code: '23505' });
});

test('a pending registration stores the CNIC encrypted and hands it back in plaintext', async () => {
  const cnic = fmt(digits());
  const email = `cnic-pending-${tag}@example.test`;
  await authRepo.upsertPendingRegistration({
    fullName: 'Pending', email, phone: null, cnic, passwordHash: 'x', role: 'landowner',
    otpCode: '123456', otpExpiresAt: new Date(Date.now() + 60000),
  });
  const { rows } = await pool.query('SELECT cnic FROM pending_registrations WHERE email = $1', [email]);
  expect(rows[0].cnic.startsWith('v1:')).toBe(true);
  expect((await authRepo.findPendingByEmail(email)).cnic).toBe(cnic);
  expect(await authRepo.findPendingByCnic(cnic)).toMatchObject({ email });
});

test('an admin finds a user by the full CNIC, and a partial CNIC finds nothing', async () => {
  const d = digits();
  const user = await newUser(fmt(d));
  const auth = { Authorization: `Bearer ${admin.token}` };

  const full = await request(app).get('/api/v1/admin/users').query({ search: fmt(d) }).set(auth);
  expect(full.status).toBe(200);
  const found = full.body.data.users.find((u) => u.id === user.id);
  expect(found).toBeDefined();
  expect(found.cnic).toBe(fmt(d));

  const partial = await request(app).get('/api/v1/admin/users').query({ search: d.slice(0, 7) }).set(auth);
  expect(partial.body.data.users.find((u) => u.id === user.id)).toBeUndefined();
});

test('a CNIC stored before encryption is converted once, then left alone', async () => {
  const cnic = fmt(digits());
  const { rows: [legacy] } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, cnic)
     VALUES ('Legacy', $1, 'x', 'landowner', $2) RETURNING id`,
    [`cnic-legacy-${tag}@example.test`, cnic],
  );
  created.push(legacy.id);

  expect(await encryptLegacyCnic(pool)).toBeGreaterThanOrEqual(1);
  const { rows: [after] } = await pool.query('SELECT cnic, cnic_hash FROM users WHERE id = $1', [legacy.id]);
  expect(after.cnic.startsWith('v1:')).toBe(true);
  expect(after.cnic_hash).toBe(cnicHash(cnic));
  expect((await authRepo.findUserById(legacy.id)).cnic).toBe(cnic);

  await encryptLegacyCnic(pool);
  const { rows: [again] } = await pool.query('SELECT cnic FROM users WHERE id = $1', [legacy.id]);
  expect(again.cnic).toBe(after.cnic);
});
