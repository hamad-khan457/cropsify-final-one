/**
 * Landowner ↔ manager messaging, scoped to a parcel.
 *
 * The rules worth testing are who can be in a conversation and who stays in it:
 * a thread can only exist between the parcel's owner and someone assigned to it,
 * and revoking that assignment ends their access to the conversation as well.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

let owner; let manager; let otherManager; let stranger;
let parcelId; let assignmentId;

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, full_name, role, email`,
    [`${role} m`, `msg-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, name: u.full_name, role: u.role,
           token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:  (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  del:  (p) => request(app).delete(p).set('Authorization', `Bearer ${u.token}`),
});

/** Open the owner↔manager thread and return its id. */
async function openThread(user = owner, body = {}) {
  const res = await as(user).post('/api/v1/messages/threads',
    { parcelId, managerId: manager.id, ...body });
  return res;
}

beforeAll(async () => {
  await pool.query('SELECT postgis_version()');
  owner = await makeUser('landowner');
  stranger = await makeUser('landowner');
  manager = await makeUser('manager');
  otherManager = await makeUser('manager');

  const p = await as(owner).post('/api/v1/parcels', { name: 'Message plot', coordinates: SQUARE });
  parcelId = p.body.data.parcel.id;
});

afterAll(async () => {
  for (const u of [owner, stranger, manager, otherManager]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

beforeEach(async () => {
  await pool.query('DELETE FROM message_threads WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM parcel_managers WHERE parcel_id = $1', [parcelId]);
  const a = await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
  assignmentId = a.body.data.assignment.id;
});

describe('opening a conversation', () => {
  it('lets the landowner start one with an assigned manager', async () => {
    const res = await openThread();
    expect(res.status).toBe(201);
    expect(res.body.data.thread.landowner_id).toBe(owner.id);
    expect(res.body.data.thread.manager_id).toBe(manager.id);
    expect(res.body.data.thread.parcel_id).toBe(parcelId);
  });

  it('returns the same thread rather than forking it', async () => {
    const first = await openThread();
    const second = await openThread();
    expect(second.body.data.thread.id).toBe(first.body.data.thread.id);

    const { rows } = await pool.query(
      'SELECT COUNT(*)::int c FROM message_threads WHERE parcel_id = $1', [parcelId]);
    expect(rows[0].c).toBe(1);
  });

  it('lets a manager open one without naming anybody', async () => {
    // The other side can only ever be the parcel's own landowner.
    const res = await as(manager).post('/api/v1/messages/threads', { parcelId });
    expect(res.status).toBe(201);
    expect(res.body.data.thread.landowner_id).toBe(owner.id);
    expect(res.body.data.thread.manager_id).toBe(manager.id);
  });

  it('refuses a manager who is not assigned to the parcel', async () => {
    const res = await openThread(owner, { managerId: otherManager.id });
    expect(res.status).toBe(422);
    expect(res.body.errors.find((e) => e.field === 'managerId')).toBeDefined();
  });

  it('needs a manager when the landowner opens it', async () => {
    const res = await as(owner).post('/api/v1/messages/threads', { parcelId });
    expect(res.status).toBe(422);
  });

  it('hides the parcel from a stranger', async () => {
    expect((await openThread(stranger)).status).toBe(404);
  });
});

describe('sending and reading', () => {
  let threadId;

  beforeEach(async () => {
    threadId = (await openThread()).body.data.thread.id;
  });

  it('delivers a message and notifies the other side only', async () => {
    const res = await as(owner).post(`/api/v1/messages/threads/${threadId}`,
      { body: 'Has the urea arrived on Plot A?' });
    expect(res.status).toBe(201);
    expect(res.body.data.message.body).toBe('Has the urea arrived on Plot A?');

    const theirs = await as(manager).get('/api/v1/notifications?unreadOnly=true');
    expect(theirs.body.data.notifications.some((n) => n.type === 'message_received')).toBe(true);

    // The sender is not told about their own message.
    const mine = await as(owner).get('/api/v1/notifications?unreadOnly=true');
    expect(mine.body.data.notifications.some((n) => n.type === 'message_received')).toBe(false);
  });

  it('returns the conversation in order', async () => {
    await as(owner).post(`/api/v1/messages/threads/${threadId}`, { body: 'first' });
    await as(manager).post(`/api/v1/messages/threads/${threadId}`, { body: 'second' });
    await as(owner).post(`/api/v1/messages/threads/${threadId}`, { body: 'third' });

    const res = await as(owner).get(`/api/v1/messages/threads/${threadId}`);
    expect(res.status).toBe(200);
    expect(res.body.data.messages.map((m) => m.body)).toEqual(['first', 'second', 'third']);
    expect(res.body.data.messages[0].sender_name).toBe(owner.name);
  });

  it('pages backwards from a cursor, not an offset', async () => {
    for (const body of ['a', 'b', 'c']) {
      await as(owner).post(`/api/v1/messages/threads/${threadId}`, { body });
    }
    const latest = await as(owner).get(`/api/v1/messages/threads/${threadId}?limit=2`);
    // Newest two, still in reading order.
    expect(latest.body.data.messages.map((m) => m.body)).toEqual(['b', 'c']);

    const older = await as(owner).get(
      `/api/v1/messages/threads/${threadId}?before=${latest.body.data.messages[0].created_at}`);
    expect(older.body.data.messages.map((m) => m.body)).toEqual(['a']);
  });

  it('counts unread for the recipient and clears it on reading', async () => {
    await as(owner).post(`/api/v1/messages/threads/${threadId}`, { body: 'one' });
    await as(owner).post(`/api/v1/messages/threads/${threadId}`, { body: 'two' });

    const managerList = await as(manager).get('/api/v1/messages/threads');
    expect(managerList.body.data.unreadTotal).toBe(2);
    expect(managerList.body.data.threads[0].unread_count).toBe(2);
    expect(managerList.body.data.threads[0].last_message).toBe('two');
    // The other person's name, not one's own.
    expect(managerList.body.data.threads[0].other_user_name).toBe(owner.name);

    // The sender never has unread messages of their own.
    expect((await as(owner).get('/api/v1/messages/unread-count')).body.data.unreadTotal).toBe(0);

    await as(manager).get(`/api/v1/messages/threads/${threadId}`);
    expect((await as(manager).get('/api/v1/messages/unread-count')).body.data.unreadTotal).toBe(0);
  });

  it('refuses an empty message', async () => {
    const res = await as(owner).post(`/api/v1/messages/threads/${threadId}`, { body: '   ' });
    expect(res.status).toBe(422);
    expect(res.body.errors.find((e) => e.field === 'body')).toBeDefined();
  });

  it('shows a third party nothing, and lets them send nothing', async () => {
    for (const intruder of [stranger, otherManager]) {
      expect((await as(intruder).get(`/api/v1/messages/threads/${threadId}`)).status).toBe(404);
      expect((await as(intruder).post(`/api/v1/messages/threads/${threadId}`, { body: 'hi' }))
        .status).toBe(404);
    }
  });

  it('rejects a malformed thread id with 422 rather than a database error', async () => {
    expect((await as(owner).get('/api/v1/messages/threads/not-a-uuid')).status).toBe(422);
  });

  it('requires a token', async () => {
    expect((await request(app).get('/api/v1/messages/threads')).status).toBe(401);
  });
});

describe('access follows the assignment', () => {
  it('drops the conversation when the manager is removed from the parcel', async () => {
    const threadId = (await openThread()).body.data.thread.id;
    await as(manager).post(`/api/v1/messages/threads/${threadId}`, { body: 'still here' });
    expect((await as(manager).get(`/api/v1/messages/threads/${threadId}`)).status).toBe(200);

    await as(owner).del(`/api/v1/managers/assignments/${assignmentId}`);

    // Being a named participant is not enough on its own — they no longer work
    // on this farm, so the conversation about it is closed to them.
    expect((await as(manager).get(`/api/v1/messages/threads/${threadId}`)).status).toBe(404);
    expect((await as(manager).post(`/api/v1/messages/threads/${threadId}`, { body: 'hello?' }))
      .status).toBe(404);
    const list = await as(manager).get('/api/v1/messages/threads');
    expect(list.body.data.threads).toHaveLength(0);
    // The list carries `last_message`, so leaving the thread in it would keep
    // leaking the newest line of every conversation.
    expect(list.body.data.unreadTotal).toBe(0);
    expect((await as(manager).get('/api/v1/messages/unread-count')).body.data.unreadTotal).toBe(0);

    // The landowner keeps the record.
    const kept = await as(owner).get(`/api/v1/messages/threads/${threadId}`);
    expect(kept.status).toBe(200);
    expect(kept.body.data.messages.map((m) => m.body)).toContain('still here');
  });

  it('gives it back when they are reassigned', async () => {
    const threadId = (await openThread()).body.data.thread.id;
    await as(owner).del(`/api/v1/managers/assignments/${assignmentId}`);
    await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });

    expect((await as(manager).get(`/api/v1/messages/threads/${threadId}`)).status).toBe(200);
  });
});

describe('one manager on two parcels is one conversation', () => {
  let secondParcelId;

  beforeEach(async () => {
    const p = await as(owner).post('/api/v1/parcels', { name: 'Second message plot' });
    secondParcelId = p.body.data.parcel.id;
    await as(owner).post('/api/v1/managers/assignments',
      { parcelId: secondParcelId, managerId: manager.id });
  });

  afterEach(async () => {
    await pool.query('DELETE FROM parcels WHERE id = $1', [secondParcelId]);
  });

  it('lists the manager once in New message, naming both parcels', async () => {
    const res = await as(owner).get('/api/v1/messages/contacts');
    const rows = res.body.data.contacts.filter((c) => c.user_id === manager.id);
    expect(rows).toHaveLength(1);
    expect(rows[0].parcel_names).toEqual(['Message plot', 'Second message plot']);
    expect(rows[0].parcel_name).toBe('Message plot · Second message plot');
  });

  it('opens the same thread from either parcel, from either side', async () => {
    const first = (await openThread()).body.data.thread;
    const viaSecond = (await openThread(owner, { parcelId: secondParcelId })).body.data.thread;
    expect(viaSecond.id).toBe(first.id);

    const fromManager = (await as(manager).post('/api/v1/messages/threads',
      { parcelId: secondParcelId })).body.data.thread;
    expect(fromManager.id).toBe(first.id);
  });

  it('moves the conversation, history and all, when its parcel no longer connects them', async () => {
    const thread = (await openThread()).body.data.thread;
    await as(owner).post(`/api/v1/messages/threads/${thread.id}`, { body: 'Before the change' });
    await as(owner).del(`/api/v1/managers/assignments/${assignmentId}`);

    const moved = (await openThread(owner, { parcelId: secondParcelId })).body.data.thread;
    expect(moved.id).toBe(thread.id);
    expect(moved.parcel_id).toBe(secondParcelId);

    const read = await as(manager).get(`/api/v1/messages/threads/${thread.id}`);
    expect(read.status).toBe(200);
    expect(read.body.data.messages.map((m) => m.body)).toContain('Before the change');
  });
});
