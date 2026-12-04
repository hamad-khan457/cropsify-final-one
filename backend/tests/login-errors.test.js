/**
 * Login tells "no such account" apart from "wrong password", so the app can
 * send someone who never signed up to Create account instead of letting them
 * retry a password that cannot work.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { hashPassword } = require('../src/utils/hash.utils');

const PASSWORD = 'Str0ng!Passw0rd';
let user;

beforeAll(async () => {
  const email = `login-err-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`;
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ('Login Error Test', $1, $2, 'landowner', TRUE) RETURNING id, email`,
    [email, await hashPassword(PASSWORD)],
  );
  user = rows[0];
});

afterAll(async () => {
  if (user?.id) await pool.query('DELETE FROM users WHERE id = $1', [user.id]);
  await pool.end();
});

describe('POST /auth/login errors', () => {
  test('an email nobody signed up with is ACCOUNT_NOT_FOUND (404)', async () => {
    const res = await request(app).post('/api/v1/auth/login')
      .send({ identifier: `nobody-${Date.now()}@example.test`, password: PASSWORD });
    expect(res.status).toBe(404);
    expect(res.body.success).toBe(false);
    expect(res.body.code).toBe('ACCOUNT_NOT_FOUND');
    expect(res.body.message).toMatch(/no account found/i);
  });

  test('a registered email with the wrong password is INVALID_CREDENTIALS (401)', async () => {
    const res = await request(app).post('/api/v1/auth/login')
      .send({ identifier: user.email, password: 'Wr0ng!Password' });
    expect(res.status).toBe(401);
    expect(res.body.code).toBe('INVALID_CREDENTIALS');
    expect(res.body.message).toMatch(/incorrect password/i);
    expect(res.body.attemptsRemaining).toBeGreaterThan(0);
  });
});
