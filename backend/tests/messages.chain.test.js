/**
 * The chain of responsibility, end to end and live:
 *
 *   landowner → managers
 *   manager   → landowner and every worker
 *   worker    → managers only
 *
 * A parcel has one manager (migration 032), so the landowner's two managers
 * are on two parcels:
 *   plot 1: landowner, manager A, workers 1 and 2
 *   plot 2: landowner, manager B
 * Every one of them has the app open (a socket each). Each allowed message
 * must reach exactly its recipient — nobody else's socket hears a thing — and
 * every other pairing is refused before anything is stored or sent.
 */
const http = require('http');
const request = require('supertest');
const WebSocket = require('ws');
const app = require('../src/app');
const realtime = require('../src/realtime');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

let server; let url;
let owner; let mgrA; let mgrB; let w1; let w2;
let everyone;
let plot1; let plot2;
const sockets = new Map();

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];

async function makeUser(role, label) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, full_name, role, email`,
    [label, `chain-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, name: u.full_name, role: u.role,
           token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:  (p) => request(server).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(server).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

function connect(user) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(`${url}${realtime.PATH}`, {
      headers: { Authorization: `Bearer ${user.token}` },
    });
    ws.frames = [];
    ws.on('message', (raw) => ws.frames.push(JSON.parse(raw.toString())));
    ws.once('open', () => resolve(ws));
    ws.once('error', reject);
  });
}

const wait = (ms) => new Promise((r) => setTimeout(r, ms));

/** Open (or reuse) the conversation from → to about a plot, and send one line in it. */
async function send(from, to, body, parcelId = plot1) {
  const opened = await as(from).post('/api/v1/messages/threads', { parcelId, userId: to.id });
  if (opened.status !== 201) return { opened };
  const threadId = opened.body.data.thread.id;
  const sent = await as(from).post(`/api/v1/messages/threads/${threadId}`, { body });
  return { opened, sent, threadId };
}

/** Who received a live frame since the last check, as labels. */
async function heardBy() {
  await wait(300);
  const heard = [];
  for (const u of everyone) {
    const ws = sockets.get(u.id);
    for (const f of ws.frames) heard.push({ who: u.name, body: f.data.message.body, from: f.data.message.sender_id });
    ws.frames = [];
  }
  return heard;
}

beforeAll(async () => {
  server = http.createServer(app);
  realtime.attach(server);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  url = `ws://127.0.0.1:${server.address().port}`;

  owner = await makeUser('landowner', 'Landowner');
  mgrA = await makeUser('manager', 'Manager A');
  mgrB = await makeUser('manager', 'Manager B');
  w1 = await makeUser('worker', 'Worker 1');
  w2 = await makeUser('worker', 'Worker 2');
  everyone = [owner, mgrA, mgrB, w1, w2];

  const plot = async (name, manager) => {
    const p = await as(owner).post('/api/v1/parcels', { name, coordinates: SQUARE });
    const id = p.body.data.parcel.id;
    const a = await as(owner).post('/api/v1/managers/assignments', { parcelId: id, managerId: manager.id });
    expect(a.status).toBe(201);
    return id;
  };
  plot1 = await plot('Chain plot 1', mgrA);
  plot2 = await plot('Chain plot 2', mgrB);
  for (const w of [w1, w2]) {
    await pool.query(
      `INSERT INTO workers (parcel_id, registered_by, user_id, full_name, daily_wage_pkr)
       VALUES ($1, $2, $3, $4, 1500)`, [plot1, mgrA.id, w.id, w.name]);
  }
  for (const u of everyone) sockets.set(u.id, await connect(u));
});

afterAll(async () => {
  for (const ws of sockets.values()) ws.close();
  realtime.close();
  await new Promise((r) => server.close(r));
  for (const u of everyone) if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  await pool.end();
});

beforeEach(async () => {
  await pool.query('DELETE FROM message_threads WHERE parcel_id = ANY($1)', [[plot1, plot2]]);
  await heardBy(); // start each test with every socket quiet
});

describe('who appears under New message', () => {
  const contacts = async (u) => (await as(u).get('/api/v1/messages/contacts')).body.data.contacts
    .map((c) => c.user_id).sort();
  const ids = (...us) => us.map((u) => u.id).sort();

  it('the landowner sees both managers — no workers', async () => {
    expect(await contacts(owner)).toEqual(ids(mgrA, mgrB));
  });

  it('a manager sees the landowner and both workers — not the other manager', async () => {
    expect(await contacts(mgrA)).toEqual(ids(owner, w1, w2));
  });

  it('a manager with no workers yet sees just the landowner', async () => {
    expect(await contacts(mgrB)).toEqual(ids(owner));
  });

  it('a worker sees their manager — not the landowner, the other worker, or another plot’s manager', async () => {
    expect(await contacts(w1)).toEqual(ids(mgrA));
    expect(await contacts(w2)).toEqual(ids(mgrA));
  });
});

describe('allowed: each message reaches its recipient live, and nobody else', () => {
  const allowed = [
    ['landowner → manager A', () => [owner, mgrA, plot1]],
    ['landowner → manager B', () => [owner, mgrB, plot2]],
    ['manager A → landowner', () => [mgrA, owner, plot1]],
    ['manager B → landowner', () => [mgrB, owner, plot2]],
    ['manager A → worker 1',  () => [mgrA, w1, plot1]],
    ['manager A → worker 2',  () => [mgrA, w2, plot1]],
    ['worker 1 → manager A',  () => [w1, mgrA, plot1]],
    ['worker 2 → manager A',  () => [w2, mgrA, plot1]],
  ];

  it.each(allowed)('%s', async (label, pair) => {
    const [from, to, plot] = pair();
    const { opened, sent } = await send(from, to, label, plot);
    expect(opened.status).toBe(201);
    expect(sent.status).toBe(201);
    expect(await heardBy()).toEqual([{ who: to.name, body: label, from: from.id }]);
  });

  it('a reply goes back the same way', async () => {
    const { threadId } = await send(mgrA, w1, 'Start irrigation at 6');
    await heardBy();
    const reply = await as(w1).post(`/api/v1/messages/threads/${threadId}`, { body: 'Done' });
    expect(reply.status).toBe(201);
    expect(await heardBy()).toEqual([{ who: mgrA.name, body: 'Done', from: w1.id }]);
  });
});

describe('refused: nothing is opened, stored or sent', () => {
  const refused = [
    // 422: the caller is on the plot, but that person is not theirs to message.
    ['landowner → worker 1',                () => [owner, w1, plot1], 422],
    ['landowner → worker 2',                () => [owner, w2, plot1], 422],
    ['worker 1 → landowner',                () => [w1, owner, plot1], 422],
    ['worker 1 → worker 2',                 () => [w1, w2, plot1], 422],
    ['manager A → manager B',               () => [mgrA, mgrB, plot1], 422],
    ['worker 1 → manager B (on plot 1)',    () => [w1, mgrB, plot1], 422],
    ['manager B → worker 1 (on plot 1)',    () => [mgrB, w1, plot1], 404],
    // 404: the caller has nothing to do with the plot named.
    ['worker 1 → manager B (on plot 2)',    () => [w1, mgrB, plot2], 404],
    ['manager A → landowner (on plot 2)',   () => [mgrA, owner, plot2], 404],
  ];

  it.each(refused)('%s', async (label, pair, status) => {
    const [from, to, plot] = pair();
    const { opened } = await send(from, to, label, plot);
    expect(opened.status).toBe(status);
    expect(await heardBy()).toEqual([]);
    const { rows } = await pool.query(
      'SELECT COUNT(*)::int AS n FROM message_threads WHERE parcel_id = ANY($1)', [[plot1, plot2]]);
    expect(rows[0].n).toBe(0);
  });

  it('a worker cannot write into the landowner ↔ manager conversation', async () => {
    const { threadId } = await send(owner, mgrA, 'Budget for urea');
    await heardBy();
    const res = await as(w1).post(`/api/v1/messages/threads/${threadId}`, { body: 'Hello sir' });
    expect(res.status).toBe(404);
    expect((await as(w1).get(`/api/v1/messages/threads/${threadId}`)).status).toBe(404);
    expect(await heardBy()).toEqual([]);
  });

  it('the landowner cannot write into, or read, a manager ↔ worker conversation', async () => {
    const { threadId } = await send(mgrA, w1, 'Spray row 4');
    await heardBy();
    const res = await as(owner).post(`/api/v1/messages/threads/${threadId}`, { body: 'Hi' });
    expect(res.status).toBe(404);
    expect((await as(owner).get(`/api/v1/messages/threads/${threadId}`)).status).toBe(404);
    expect(await heardBy()).toEqual([]);
  });

  it('the other worker cannot read or write a colleague’s conversation', async () => {
    const { threadId } = await send(mgrA, w1, 'Private to worker 1');
    await heardBy();
    expect((await as(w2).get(`/api/v1/messages/threads/${threadId}`)).status).toBe(404);
    expect((await as(w2).post(`/api/v1/messages/threads/${threadId}`, { body: 'x' })).status).toBe(404);
    expect(await heardBy()).toEqual([]);
  });
});
