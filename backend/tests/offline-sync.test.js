/**
 * Offline sync: queued work that arrives late, and arrives twice.
 *
 *  - Idempotency-Key: a retried request (the first reached the server, the reply
 *    did not reach the phone) is answered from the stored reply and runs once.
 *  - occurredAt: a check-in queued at 7:30 and delivered hours later keeps 7:30,
 *    within 48 h and never in the future, marked recorded_offline.
 */
const crypto = require('crypto');
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const workerService = require('../src/modules/workers/worker.service');

let owner; let manager; let workerUser; let otherWorkerUser;
let parcelId; let threadId;

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} off`, `off-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const send = (user, method, path, body, key) => {
  let r = request(app)[method](path).set('Authorization', `Bearer ${user.token}`);
  if (key) r = r.set('Idempotency-Key', key);
  return body ? r.send(body) : r;
};
const uuid = () => crypto.randomUUID();

beforeAll(async () => {
  owner = await makeUser('landowner');
  manager = await makeUser('manager');
  workerUser = await makeUser('worker');
  otherWorkerUser = await makeUser('worker');

  const p = await send(owner, 'post', '/api/v1/parcels', { name: 'Offline plot', coordinates: SQUARE });
  parcelId = p.body.data.parcel.id;
  await send(owner, 'post', '/api/v1/managers/assignments', { parcelId, managerId: manager.id });
  for (const u of [workerUser, otherWorkerUser]) {
    await pool.query(
      `INSERT INTO workers (parcel_id, registered_by, user_id, full_name, daily_wage_pkr, shift_start)
       VALUES ($1,$2,$3,'Offline worker',1000,'08:00')`, [parcelId, manager.id, u.id]);
  }
  const t = await send(manager, 'post', '/api/v1/messages/threads', { parcelId, userId: workerUser.id });
  threadId = t.body.data.thread.id;
});

afterAll(async () => {
  for (const u of [owner, manager, workerUser, otherWorkerUser]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

const messagesIn = async () => (await pool.query(
  'SELECT body FROM messages WHERE thread_id = $1', [threadId])).rows;

describe('Idempotency-Key — a retried request runs once', () => {
  beforeEach(() => pool.query('DELETE FROM messages WHERE thread_id = $1', [threadId]));

  it('the same message sent twice with one key is stored once, and both get the same reply', async () => {
    const key = uuid();
    const first = await send(workerUser, 'post', `/api/v1/messages/threads/${threadId}`, { body: 'Pump is fixed' }, key);
    const second = await send(workerUser, 'post', `/api/v1/messages/threads/${threadId}`, { body: 'Pump is fixed' }, key);

    expect(first.status).toBe(201);
    expect(second.status).toBe(201);
    expect(second.headers['idempotent-replay']).toBe('true');
    expect(second.body.data.message.id).toBe(first.body.data.message.id);
    expect(await messagesIn()).toHaveLength(1);
  });

  it('without a key, behaviour is unchanged — two sends are two messages', async () => {
    await send(workerUser, 'post', `/api/v1/messages/threads/${threadId}`, { body: 'one' });
    await send(workerUser, 'post', `/api/v1/messages/threads/${threadId}`, { body: 'one' });
    expect(await messagesIn()).toHaveLength(2);
  });

  it('a replayed upload does not store the file twice', async () => {
    const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(32, 1)]);
    const key = uuid();
    const upload = () => request(app).post('/api/v1/attachments')
      .set('Authorization', `Bearer ${manager.token}`).set('Idempotency-Key', key)
      .field('kind', 'task_proof')
      .attach('file', JPEG, { filename: 'p.jpg', contentType: 'image/jpeg' });
    const a = await upload();
    const b = await upload();
    expect(b.body.data.attachment.id).toBe(a.body.data.attachment.id);
    const { rows } = await pool.query(
      'SELECT COUNT(*)::int c FROM attachments WHERE uploaded_by = $1', [manager.id]);
    expect(rows[0].c).toBe(1);
  });

  it('keys belong to one user: the same key from someone else is a separate request', async () => {
    const key = uuid();
    await send(workerUser, 'post', `/api/v1/messages/threads/${threadId}`, { body: 'from worker' }, key);
    const fromManager = await send(manager, 'post', `/api/v1/messages/threads/${threadId}`, { body: 'from manager' }, key);
    expect(fromManager.headers['idempotent-replay']).toBeUndefined();
    expect((await messagesIn()).map((m) => m.body).sort()).toEqual(['from manager', 'from worker']);
  });

  it('a failed request is not remembered, so its retry runs for real', async () => {
    const key = uuid();
    const bad = await send(workerUser, 'post', `/api/v1/messages/threads/${threadId}`, { body: '  ' }, key);
    expect(bad.status).toBe(422);
    const good = await send(workerUser, 'post', `/api/v1/messages/threads/${threadId}`, { body: 'fixed text' }, key);
    expect(good.status).toBe(201);
    expect(good.headers['idempotent-replay']).toBeUndefined();
  });

  it('refuses a key reused for a different request, and a key that is not a UUID', async () => {
    const key = uuid();
    await send(workerUser, 'post', `/api/v1/messages/threads/${threadId}`, { body: 'first' }, key);
    const reused = await send(workerUser, 'post', '/api/v1/workers/attendance/check-out', {}, key);
    expect(reused.status).toBe(422);
    expect(reused.body.errors[0].field).toBe('Idempotency-Key');

    const junk = await send(workerUser, 'post', `/api/v1/messages/threads/${threadId}`, { body: 'x' }, 'not-a-uuid');
    expect(junk.status).toBe(422);
  });
});

describe('occurredAt — the time a queued check-in really happened', () => {
  beforeEach(() => pool.query(
    `DELETE FROM attendance WHERE worker_id IN (SELECT id FROM workers WHERE user_id = ANY($1))`,
    [[workerUser.id, otherWorkerUser.id]]));

  // The service takes its clock as an argument, so "4 hours later" is exact.
  const NOW = new Date();
  const hoursAgo = (h) => new Date(NOW.getTime() - h * 3600 * 1000);

  it('keeps the phone\'s time, marks the record offline, and keeps the receive time beside it', async () => {
    const at = hoursAgo(4);
    const { attendance } = await workerService.checkIn(workerUser.id,
      { lat: 33.6, lng: 73.0, occurredAt: at.toISOString() }, NOW);

    expect(new Date(attendance.check_in_at).getTime()).toBe(at.getTime());
    expect(attendance.recorded_offline).toBe(true);
    expect(attendance.check_in_received_at).not.toBeNull();
    expect(new Date(attendance.check_in_received_at).getTime())
      .toBeGreaterThan(at.getTime());
  });

  it('decides late or on time by when they arrived, not when the signal came back', () => {
    const worker = { shift_start: '08:00' };
    // 07:30 and 11:00 in Karachi (UTC+5).
    const arrived = new Date('2026-10-13T02:30:00Z');
    const synced = new Date('2026-10-13T06:00:00Z');
    expect(workerService.arrivalStatus(worker, arrived).status).toBe('present');
    expect(workerService.arrivalStatus(worker, synced).status).toBe('late');
  });

  it('a live check-in is unchanged: server time, not offline', async () => {
    const res = await send(otherWorkerUser, 'post', '/api/v1/workers/attendance/check-in', { lat: 33.6, lng: 73.0 });
    expect(res.status).toBe(201);
    expect(res.body.data.attendance.recorded_offline).toBe(false);
  });

  it('refuses a time more than 48 hours old, or in the future, on the field', async () => {
    const old = await send(workerUser, 'post', '/api/v1/workers/attendance/check-in',
      { occurredAt: hoursAgo(72).toISOString() });
    expect(old.status).toBe(422);
    expect(old.body.errors[0].field).toBe('occurredAt');

    const future = await send(workerUser, 'post', '/api/v1/workers/attendance/check-in',
      { occurredAt: new Date(Date.now() + 3600 * 1000).toISOString() });
    expect(future.status).toBe(422);
    expect(future.body.errors[0].field).toBe('occurredAt');
  });

  it('a queued check-out closes the day at the phone\'s time', async () => {
    const inAt = new Date(Date.now() - 3 * 3600 * 1000);
    const outAt = new Date(Date.now() - 1 * 3600 * 1000);
    const checkIn = await send(workerUser, 'post', '/api/v1/workers/attendance/check-in',
      { occurredAt: inAt.toISOString() });
    expect(checkIn.status).toBe(201);

    const res = await send(workerUser, 'post', '/api/v1/workers/attendance/check-out',
      { occurredAt: outAt.toISOString() }, uuid());
    expect(res.status).toBe(200);
    expect(new Date(res.body.data.attendance.check_out_at).getTime()).toBe(outAt.getTime());
    expect(res.body.data.attendance.recorded_offline).toBe(true);
  });
});
