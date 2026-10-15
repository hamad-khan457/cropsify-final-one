/**
 * Messaging along the chain of responsibility, and voice messages.
 *
 *   landowner ↔ manager ↔ worker — never landowner ↔ worker.
 *
 * A worker can only be messaged once their Cropsify account is linked to the
 * worker record on the parcel (workers.user_id).
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

let owner; let manager; let worker; let otherWorker; let stranger;
let parcelId; let assignmentId; let workerRowId;

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];

// The start of an .m4a: a box size, then `ftyp` four bytes in — what the
// attachment check looks for — and a little padding standing in for audio.
const M4A = Buffer.concat([
  Buffer.from([0x00, 0x00, 0x00, 0x18]), Buffer.from('ftypM4A '), Buffer.alloc(64, 7),
]);

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, full_name, role, email`,
    [`${role} vw`, `vw-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, role: u.role, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:  (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  del:  (p) => request(app).delete(p).set('Authorization', `Bearer ${u.token}`),
});

async function uploadVoice(user, bytes = M4A, mime = 'audio/mp4') {
  return request(app).post('/api/v1/attachments')
    .set('Authorization', `Bearer ${user.token}`)
    .field('kind', 'voice_message')
    .attach('file', bytes, { filename: 'note.m4a', contentType: mime });
}

beforeAll(async () => {
  owner = await makeUser('landowner');
  manager = await makeUser('manager');
  worker = await makeUser('worker');
  otherWorker = await makeUser('worker');
  stranger = await makeUser('manager');

  const p = await as(owner).post('/api/v1/parcels', { name: 'Chain plot', coordinates: SQUARE });
  parcelId = p.body.data.parcel.id;
  const a = await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
  assignmentId = a.body.data.assignment.id;

  const { rows } = await pool.query(
    `INSERT INTO workers (parcel_id, registered_by, user_id, full_name, daily_wage_pkr)
     VALUES ($1, $2, $3, 'Linked worker', 1500) RETURNING id`, [parcelId, manager.id, worker.id]);
  workerRowId = rows[0].id;
});

afterAll(async () => {
  for (const u of [owner, manager, worker, otherWorker, stranger]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

beforeEach(async () => {
  await pool.query('DELETE FROM message_threads WHERE parcel_id = $1', [parcelId]);
  await pool.query('UPDATE workers SET is_active = TRUE WHERE id = $1', [workerRowId]);
});

describe('who may message whom', () => {
  it('a manager opens a conversation with a worker on their parcel', async () => {
    const res = await as(manager).post('/api/v1/messages/threads', { parcelId, userId: worker.id });
    expect(res.status).toBe(201);
    expect(res.body.data.thread.kind).toBe('manager_worker');
    expect(res.body.data.thread.landowner_id).toBeNull();
  });

  it('a worker opens one with their manager — the same thread, not a fork', async () => {
    const fromManager = await as(manager).post('/api/v1/messages/threads', { parcelId, userId: worker.id });
    const fromWorker = await as(worker).post('/api/v1/messages/threads', { parcelId, userId: manager.id });
    expect(fromWorker.status).toBe(201);
    expect(fromWorker.body.data.thread.id).toBe(fromManager.body.data.thread.id);
  });

  it('a landowner cannot message a worker, nor a worker the landowner', async () => {
    const down = await as(owner).post('/api/v1/messages/threads', { parcelId, userId: worker.id });
    expect(down.status).toBe(422);
    const up = await as(worker).post('/api/v1/messages/threads', { parcelId, userId: owner.id });
    expect(up.status).toBe(422);
  });

  it('nobody off the parcel can open anything on it', async () => {
    expect((await as(otherWorker).post('/api/v1/messages/threads', { parcelId, userId: manager.id }))
      .status).toBe(404);
    expect((await as(stranger).post('/api/v1/messages/threads', { parcelId, userId: worker.id }))
      .status).toBe(404);
  });

  it('the landowner does not see the manager’s chats with workers', async () => {
    await as(manager).post('/api/v1/messages/threads', { parcelId, userId: worker.id });
    const list = (await as(owner).get('/api/v1/messages/threads')).body.data.threads;
    expect(list.find((t) => t.kind === 'manager_worker')).toBeUndefined();
  });

  it('a worker taken off the parcel loses the conversation; the manager keeps it', async () => {
    const threadId = (await as(manager).post('/api/v1/messages/threads',
      { parcelId, userId: worker.id })).body.data.thread.id;
    await as(worker).post(`/api/v1/messages/threads/${threadId}`, { body: 'Water pump is broken' });

    await pool.query('UPDATE workers SET is_active = FALSE WHERE id = $1', [workerRowId]);
    expect((await as(worker).get(`/api/v1/messages/threads/${threadId}`)).status).toBe(404);
    expect((await as(worker).get('/api/v1/messages/threads')).body.data.threads).toHaveLength(0);
    expect((await as(manager).get(`/api/v1/messages/threads/${threadId}`)).status).toBe(200);
  });
});

describe('contacts — who each person can start a conversation with', () => {
  const names = (res) => res.body.data.contacts.map((c) => `${c.role}:${c.user_id}`);

  it('landowner sees managers; manager sees landowner and workers; worker sees managers', async () => {
    const lo = names(await as(owner).get('/api/v1/messages/contacts'));
    expect(lo).toEqual([`manager:${manager.id}`]);

    const mgr = names(await as(manager).get('/api/v1/messages/contacts'));
    expect(mgr).toEqual(expect.arrayContaining([`landowner:${owner.id}`, `worker:${worker.id}`]));

    const wk = names(await as(worker).get('/api/v1/messages/contacts'));
    expect(wk).toEqual([`manager:${manager.id}`]);
  });

  it('each contact says which parcel it is through', async () => {
    const [c] = (await as(worker).get('/api/v1/messages/contacts')).body.data.contacts;
    expect(c).toEqual(expect.objectContaining({ parcel_id: parcelId, parcel_name: 'Chain plot' }));
  });
});

describe('voice messages', () => {
  let threadId;
  beforeEach(async () => {
    threadId = (await as(manager).post('/api/v1/messages/threads',
      { parcelId, userId: worker.id })).body.data.thread.id;
  });

  it('upload, send, and the other side can play it', async () => {
    const up = await uploadVoice(worker);
    expect(up.status).toBe(201);
    expect(up.body.data.attachment.mime_type).toBe('audio/mp4');

    const sent = await as(worker).post(`/api/v1/messages/threads/${threadId}`,
      { kind: 'voice', attachmentId: up.body.data.attachment.id, durationMs: 12400 });
    expect(sent.status).toBe(201);
    expect(sent.body.data.message).toEqual(expect.objectContaining({
      kind: 'voice', duration_ms: 12400, attachment_id: up.body.data.attachment.id,
    }));

    // The manager — not the uploader — can download it to play it.
    const file = await request(app).get(`/api/v1/attachments/${up.body.data.attachment.id}/file`)
      .set('Authorization', `Bearer ${manager.token}`);
    expect(file.status).toBe(200);

    // The conversation lists it as a voice message, with its length.
    const list = (await as(manager).get('/api/v1/messages/threads')).body.data.threads;
    expect(list[0]).toEqual(expect.objectContaining({
      last_message_kind: 'voice', last_message_duration_ms: 12400,
    }));
  });

  it('someone outside the conversation cannot play it', async () => {
    const up = await uploadVoice(worker);
    await as(worker).post(`/api/v1/messages/threads/${threadId}`,
      { kind: 'voice', attachmentId: up.body.data.attachment.id, durationMs: 3000 });
    const file = await request(app).get(`/api/v1/attachments/${up.body.data.attachment.id}/file`)
      .set('Authorization', `Bearer ${owner.token}`);
    expect(file.status).toBe(404);
  });

  it('notifies the other side with a short "voice message" line', async () => {
    const up = await uploadVoice(manager);
    await as(manager).post(`/api/v1/messages/threads/${threadId}`,
      { kind: 'voice', attachmentId: up.body.data.attachment.id, durationMs: 65000 });
    const { rows } = await pool.query(
      `SELECT body FROM notifications WHERE user_id = $1 AND type = 'message_received'
       ORDER BY created_at DESC LIMIT 1`, [worker.id]);
    expect(rows[0].body).toBe('Voice message (1:05)');
  });

  it('refuses someone else’s recording, a non-recording, or a bad length', async () => {
    const theirs = await uploadVoice(manager);
    const stolen = await as(worker).post(`/api/v1/messages/threads/${threadId}`,
      { kind: 'voice', attachmentId: theirs.body.data.attachment.id, durationMs: 3000 });
    expect(stolen.status).toBe(422);

    const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(32, 1)]);
    const photo = await request(app).post('/api/v1/attachments')
      .set('Authorization', `Bearer ${worker.token}`)
      .field('kind', 'task_proof')
      .attach('file', JPEG, { filename: 'p.jpg', contentType: 'image/jpeg' });
    const notVoice = await as(worker).post(`/api/v1/messages/threads/${threadId}`,
      { kind: 'voice', attachmentId: photo.body.data.attachment.id, durationMs: 3000 });
    expect(notVoice.status).toBe(422);

    const mine = await uploadVoice(worker);
    const tooLong = await as(worker).post(`/api/v1/messages/threads/${threadId}`,
      { kind: 'voice', attachmentId: mine.body.data.attachment.id, durationMs: 10 * 60 * 1000 });
    expect(tooLong.status).toBe(422);
  });

  it('a voice upload must really be audio, and audio cannot pose as a receipt', async () => {
    const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(32, 1)]);
    const fake = await uploadVoice(worker, JPEG, 'audio/mp4');
    expect(fake.status).toBe(422);

    const audioAsReceipt = await request(app).post('/api/v1/attachments')
      .set('Authorization', `Bearer ${worker.token}`)
      .field('kind', 'expense_receipt')
      .attach('file', M4A, { filename: 'r.m4a', contentType: 'audio/mp4' });
    expect(audioAsReceipt.status).toBe(422);
  });

  it('text still needs words', async () => {
    const res = await as(worker).post(`/api/v1/messages/threads/${threadId}`, { body: '  ' });
    expect(res.status).toBe(422);
    expect(res.body.errors.find((e) => e.field === 'body')).toBeDefined();
  });
});
