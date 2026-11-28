/**
 * Live messages over the WebSocket (src/realtime).
 *
 * What matters: only a signed-in user gets a socket, a message reaches the
 * other person's open app the moment it is sent, and nobody hears a
 * conversation they are no longer part of.
 */
const http = require('http');
const jwt = require('jsonwebtoken');
const request = require('supertest');
const WebSocket = require('ws');
const app = require('../src/app');
const realtime = require('../src/realtime');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

let server; let url;
let owner; let manager;
let parcelId; let assignmentId; let threadId;

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, full_name, role, email`,
    [`${role} rt`, `rt-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, name: u.full_name, role: u.role,
           token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  post: (p, b) => request(server).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  del:  (p) => request(server).delete(p).set('Authorization', `Bearer ${u.token}`),
});

/** Open a socket; resolves once connected, rejects with the HTTP status if refused. */
function connect(token, path = realtime.PATH) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(`${url}${path}`, {
      headers: token ? { Authorization: `Bearer ${token}` } : {},
    });
    ws.frames = [];
    ws.on('message', (raw) => ws.frames.push(JSON.parse(raw.toString())));
    ws.once('open', () => resolve(ws));
    ws.once('unexpected-response', (_req, res) => reject(Object.assign(new Error('refused'), { status: res.statusCode })));
    ws.once('error', reject);
  });
}

const wait = (ms) => new Promise((r) => setTimeout(r, ms));

/** The frames a socket has received within a short window. */
async function framesAfter(ws, ms = 300) {
  await wait(ms);
  return ws.frames;
}

beforeAll(async () => {
  server = http.createServer(app);
  realtime.attach(server);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  url = `ws://127.0.0.1:${server.address().port}`;

  owner = await makeUser('landowner');
  manager = await makeUser('manager');
  const p = await as(owner).post('/api/v1/parcels', { name: 'Realtime plot', coordinates: SQUARE });
  parcelId = p.body.data.parcel.id;
});

afterAll(async () => {
  realtime.close();
  await new Promise((r) => server.close(r));
  for (const u of [owner, manager]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

beforeEach(async () => {
  await pool.query('DELETE FROM message_threads WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM parcel_managers WHERE parcel_id = $1', [parcelId]);
  const a = await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
  assignmentId = a.body.data.assignment.id;
  const t = await as(owner).post('/api/v1/messages/threads', { parcelId, managerId: manager.id });
  threadId = t.body.data.thread.id;
});

describe('connecting', () => {
  it('refuses a socket without a token', async () => {
    await expect(connect(null)).rejects.toMatchObject({ status: 401 });
  });

  it('refuses a forged token', async () => {
    const forged = jwt.sign({ sub: manager.id, role: 'manager' }, 'not-the-secret', { expiresIn: '5m' });
    await expect(connect(forged)).rejects.toMatchObject({ status: 401 });
  });

  it('refuses any other path', async () => {
    await expect(connect(manager.token, '/api/v1/elsewhere')).rejects.toMatchObject({ status: 404 });
  });

  it('closes the socket when the token expires', async () => {
    const shortLived = jwt.sign({ sub: manager.id, role: 'manager' },
      process.env.JWT_ACCESS_SECRET, { expiresIn: '1s' });
    const ws = await connect(shortLived);
    const code = await new Promise((r) => ws.once('close', (c) => r(c)));
    expect(code).toBe(4001);
  });
});

describe('live messages', () => {
  it('delivers a message to the other person the moment it is sent', async () => {
    const ws = await connect(manager.token);
    const sent = await as(owner).post(`/api/v1/messages/threads/${threadId}`, { body: 'Water the north field' });
    expect(sent.status).toBe(201);

    const frames = await framesAfter(ws);
    ws.close();
    expect(frames).toHaveLength(1);
    expect(frames[0].event).toBe('message.new');
    expect(frames[0].data.threadId).toBe(threadId);
    expect(frames[0].data.message).toMatchObject({
      id: sent.body.data.message.id,
      thread_id: threadId,
      sender_id: owner.id,
      sender_name: owner.name,
      kind: 'text',
      body: 'Water the north field',
    });
  });

  it('does not echo the message back to the sender', async () => {
    const ws = await connect(owner.token);
    await as(owner).post(`/api/v1/messages/threads/${threadId}`, { body: 'Only for the manager' });
    const frames = await framesAfter(ws);
    ws.close();
    expect(frames).toHaveLength(0);
  });

  it('reaches every app the recipient has open', async () => {
    const phone = await connect(manager.token);
    const tablet = await connect(manager.token);
    await as(owner).post(`/api/v1/messages/threads/${threadId}`, { body: 'Both screens' });
    await wait(300);
    phone.close(); tablet.close();
    expect(phone.frames).toHaveLength(1);
    expect(tablet.frames).toHaveLength(1);
  });

  it('stops once the manager is no longer assigned to the parcel', async () => {
    const ws = await connect(manager.token);
    await as(owner).del(`/api/v1/managers/assignments/${assignmentId}`);
    // The landowner keeps the conversation; only the manager loses it.
    const sent = await as(owner).post(`/api/v1/messages/threads/${threadId}`, { body: 'After the handover' });
    expect(sent.status).toBe(201);
    const frames = await framesAfter(ws);
    ws.close();
    expect(frames).toHaveLength(0);
  });
});
