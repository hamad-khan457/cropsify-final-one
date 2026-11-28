/**
 * Content moderation (M10 FE-2).
 *
 * What must hold: only someone shown the content (and not its author) can
 * report it; the word list flags abuse on write and labels it so; an admin
 * decision needs a reason and lands in the audit log; hiding withholds the
 * content without deleting it; the author can appeal once; an overturned hide
 * restores the content; and evidence can never be hidden, not even in SQL.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const wordlist = require('../src/modules/moderation/moderation.wordlist');

let admin; let owner; let manager; let worker; let stranger;
let parcelId; let threadId; let workerRowId;

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(64, 1)]);

async function makeUser(role) {
  const email = `mod-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`;
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} mod`, email, role],
  );
  const u = rows[0];
  return { id: u.id, email: u.email, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:  (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  put:  (p, b) => request(app).put(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

async function send(from, body) {
  const res = await as(from).post(`/api/v1/messages/threads/${threadId}`, { body });
  expect(res.status).toBe(201);
  return res.body.data.message.id;
}

const reportsFor = async (entityId) => (await pool.query(
  'SELECT * FROM content_reports WHERE entity_id = $1 ORDER BY created_at', [entityId])).rows;

const auditFor = async (reportId) => (await pool.query(
  'SELECT action, reason, admin_id FROM admin_audit_log WHERE target_id = $1 ORDER BY id', [reportId])).rows;

beforeAll(async () => {
  admin = await makeUser('admin');
  owner = await makeUser('landowner');
  manager = await makeUser('manager');
  worker = await makeUser('worker');
  stranger = await makeUser('landowner');

  const p = await as(owner).post('/api/v1/parcels', { name: 'Moderation plot', coordinates: SQUARE });
  parcelId = p.body.data.parcel.id;
  await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
  const t = await as(owner).post('/api/v1/messages/threads', { parcelId, userId: manager.id });
  threadId = t.body.data.thread.id;

  const { rows } = await pool.query(
    `INSERT INTO workers (parcel_id, registered_by, user_id, full_name, daily_wage_pkr)
     VALUES ($1, $2, $3, 'Rated worker', 1500) RETURNING id`, [parcelId, manager.id, worker.id]);
  workerRowId = rows[0].id;
});

afterAll(async () => {
  // Reports cascade with their owner; audit rows stay (append-only).
  for (const u of [owner, manager, worker, stranger, admin]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

describe('the word list', () => {
  it('matches whole words in English, Roman Urdu and Urdu script', () => {
    expect(wordlist.match('you are a BITCH')).toEqual(['bitch']);
    expect(wordlist.match('tum harami ho')).toEqual(['harami']);
    expect(wordlist.match('وہ حرامی ہے')).toEqual(['حرامی']);
    expect(wordlist.match('bhen chod')).toContain('bhen chod');
  });

  it('sees through stretched letters but not into longer words', () => {
    expect(wordlist.match('shiiiiit')).toEqual(['shit']);
    expect(wordlist.match('Scunthorpe is a town')).toEqual([]);
    expect(wordlist.match('the dog chased the goats')).toEqual([]);
  });

  it('flags an abusive message on send, labelled as the word list', async () => {
    const id = await send(manager, 'Listen you harami, the water is late');
    const [r] = await reportsFor(id);
    expect(r.source).toBe('word_list');
    expect(r.reporter_id).toBeNull();
    expect(r.content_owner_id).toBe(manager.id);
    expect(r.matched_terms).toEqual(['harami']);

    const q = await as(admin).get('/api/v1/admin/moderation/reports?source=word_list');
    const row = q.body.data.reports.find((x) => x.id === r.id);
    expect(row.flagged_by).toBe('flagged by word list');
    expect(row.content.text).toMatch(/harami/);
  });

  it('leaves clean text alone', async () => {
    const id = await send(owner, 'Please irrigate the north side tomorrow');
    expect(await reportsFor(id)).toHaveLength(0);
  });

  it('flags a worker rating comment', async () => {
    const res = await as(manager).post(`/api/v1/workers/${workerRowId}/ratings`,
      { stars: 1, feedback: 'Lazy kamina, came late every day' });
    expect(res.status).toBe(201);
    const id = res.body.data.rating.id;
    expect((await reportsFor(id))[0].entity_type).toBe('worker_rating');
  });
});

describe('reporting from the app', () => {
  it('the other person in the conversation can report a message', async () => {
    const id = await send(manager, 'Pay me or else');
    const res = await as(owner).post('/api/v1/moderation/reports',
      { entityType: 'message', entityId: id, reason: 'Threatening' });
    expect(res.status).toBe(201);
    const [r] = await reportsFor(id);
    expect(r.reporter_id).toBe(owner.id);
    expect(r.content_owner_id).toBe(manager.id);
  });

  it('reporting twice counts once', async () => {
    const id = await send(manager, 'Second rude line');
    await as(owner).post('/api/v1/moderation/reports', { entityType: 'message', entityId: id, reason: 'Rude' });
    const again = await as(owner).post('/api/v1/moderation/reports',
      { entityType: 'message', entityId: id, reason: 'Rude' });
    expect(again.status).toBe(200);
    expect(again.body.data.alreadyReported).toBe(true);
    expect((await reportsFor(id))[0].report_count).toBe(1);
  });

  it('is 404 for someone outside the conversation', async () => {
    const id = await send(manager, 'Not for strangers');
    const res = await as(stranger).post('/api/v1/moderation/reports',
      { entityType: 'message', entityId: id, reason: 'Rude' });
    expect(res.status).toBe(404);
    expect(await reportsFor(id)).toHaveLength(0);
  });

  it('refuses a report on your own message', async () => {
    const id = await send(owner, 'My own words');
    const res = await as(owner).post('/api/v1/moderation/reports',
      { entityType: 'message', entityId: id, reason: 'Oops' });
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('entityId');
  });

  it('a profile photo in use can be reported by someone else', async () => {
    const up = await request(app).post('/api/v1/attachments')
      .set('Authorization', `Bearer ${manager.token}`)
      .field('kind', 'profile_photo')
      .attach('file', JPEG, { filename: 'me.jpg', contentType: 'image/jpeg' });
    expect(up.status).toBe(201);
    const photoId = up.body.data.attachment.id;
    expect((await as(manager).put('/api/v1/users/me/photo', { attachmentId: photoId })).status).toBe(200);

    const res = await as(stranger).post('/api/v1/moderation/reports',
      { entityType: 'profile_photo', entityId: photoId, reason: 'Offensive picture' });
    expect(res.status).toBe(201);
    const [r] = await reportsFor(photoId);

    // Hidden: others get 404 for the file; the admin reviewing it still can open it.
    const hide = await as(admin).post(`/api/v1/admin/moderation/reports/${r.id}/resolve`,
      { action: 'hide', reason: 'Offensive gesture in the photo' });
    expect(hide.status).toBe(200);
    expect((await as(stranger).get(`/api/v1/attachments/${photoId}/file`)).status).toBe(404);
    expect((await as(admin).get(`/api/v1/attachments/${photoId}/file`)).status).toBe(200);
  });

  it('cannot reach evidence: task proof is not a reportable type', async () => {
    const res = await as(owner).post('/api/v1/moderation/reports',
      { entityType: 'task_proof', entityId: parcelId, reason: 'Fake photo' });
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('entityType');
  });
});

describe('admin decisions', () => {
  let messageId; let reportId;

  beforeAll(async () => {
    messageId = await send(manager, 'You fucking idiot');
    reportId = (await reportsFor(messageId))[0].id;
  });

  it('is closed to everyone but an admin', async () => {
    expect((await as(owner).get('/api/v1/admin/moderation/reports')).status).toBe(403);
    expect((await as(owner).post(`/api/v1/admin/moderation/reports/${reportId}/resolve`,
      { action: 'hide', reason: 'Trying it myself' })).status).toBe(403);
  });

  it('needs a reason', async () => {
    const res = await as(admin).post(`/api/v1/admin/moderation/reports/${reportId}/resolve`, { action: 'hide' });
    expect(res.status).toBe(422);
    expect(res.body.errors.some((e) => e.field === 'reason')).toBe(true);
  });

  it('hides: the message keeps its place, loses its words, is not deleted, and is audited', async () => {
    const res = await as(admin).post(`/api/v1/admin/moderation/reports/${reportId}/resolve`,
      { action: 'hide', reason: 'Abusive language towards the landowner' });
    expect(res.status).toBe(200);
    expect(res.body.data.report.status).toBe('actioned');

    const thread = await as(owner).get(`/api/v1/messages/threads/${threadId}`);
    const shown = thread.body.data.messages.find((m) => m.id === messageId);
    expect(shown.body).toBe('');
    expect(shown.hidden_at).not.toBeNull();

    const { rows } = await pool.query('SELECT body FROM messages WHERE id = $1', [messageId]);
    expect(rows[0].body).toBe('You fucking idiot');

    const audit = await auditFor(reportId);
    expect(audit).toEqual([expect.objectContaining({
      action: 'moderation.hide', reason: 'Abusive language towards the landowner', admin_id: admin.id,
    })]);

    const { rows: n } = await pool.query(
      `SELECT type FROM notifications WHERE user_id = $1 AND entity_id = $2`, [manager.id, reportId]);
    expect(n.map((x) => x.type)).toEqual(['moderation_hidden']);
  });

  it('will not decide the same report twice', async () => {
    const res = await as(admin).post(`/api/v1/admin/moderation/reports/${reportId}/resolve`,
      { action: 'dismiss', reason: 'Changed my mind' });
    expect(res.status).toBe(409);
  });

  it('the author sees it and may appeal — once', async () => {
    const mine = await as(manager).get('/api/v1/moderation/mine');
    const notice = mine.body.data.notices.find((x) => x.id === reportId);
    expect(notice.canAppeal).toBe(true);
    expect(notice.reason).toMatch(/Abusive/);

    expect((await as(owner).post(`/api/v1/moderation/reports/${reportId}/appeal`,
      { text: 'Not my message to appeal' })).status).toBe(404);

    const first = await as(manager).post(`/api/v1/moderation/reports/${reportId}/appeal`,
      { text: 'It was a joke between us, we are cousins' });
    expect(first.status).toBe(200);
    expect(first.body.data.report.status).toBe('appealed');

    const queue = await as(admin).get('/api/v1/admin/moderation/reports?status=appealed');
    expect(queue.body.data.reports.map((r) => r.id)).toContain(reportId);
  });

  it('overturning a hide restores the message, and a second appeal is refused', async () => {
    const res = await as(admin).post(`/api/v1/admin/moderation/reports/${reportId}/appeal-decision`,
      { decision: 'overturn', reason: 'The landowner confirms it was banter' });
    expect(res.status).toBe(200);
    expect(res.body.data.report.status).toBe('overturned');

    const thread = await as(owner).get(`/api/v1/messages/threads/${threadId}`);
    const shown = thread.body.data.messages.find((m) => m.id === messageId);
    expect(shown.body).toBe('You fucking idiot');
    expect(shown.hidden_at).toBeNull();

    expect((await auditFor(reportId)).map((a) => a.action)).toEqual(['moderation.hide', 'moderation.overturn']);

    const again = await as(manager).post(`/api/v1/moderation/reports/${reportId}/appeal`,
      { text: 'Appealing a second time' });
    expect(again.status).toBe(409);
  });

  it('warns without hiding, and notifies the author', async () => {
    const id = await send(manager, 'Shut up bitch');
    const r = (await reportsFor(id))[0];
    const res = await as(admin).post(`/api/v1/admin/moderation/reports/${r.id}/resolve`,
      { action: 'warn', reason: 'Keep it civil please' });
    expect(res.status).toBe(200);
    const { rows } = await pool.query('SELECT hidden_at FROM messages WHERE id = $1', [id]);
    expect(rows[0].hidden_at).toBeNull();
    const { rows: n } = await pool.query(
      'SELECT type FROM notifications WHERE user_id = $1 AND entity_id = $2', [manager.id, r.id]);
    expect(n.map((x) => x.type)).toEqual(['moderation_warning']);
  });
});

describe('evidence is out of reach', () => {
  it('the database refuses hidden_at on any attachment but a profile photo', async () => {
    const { rows } = await pool.query(
      `INSERT INTO attachments (uploaded_by, kind, mime_type, size_bytes, storage_path)
       VALUES ($1, 'task_proof', 'image/jpeg', 10, 'test/proof.jpg') RETURNING id`, [manager.id]);
    await expect(pool.query('UPDATE attachments SET hidden_at = NOW() WHERE id = $1', [rows[0].id]))
      .rejects.toThrow(/attachments_hidden_kind_check/);
    await pool.query('DELETE FROM attachments WHERE id = $1', [rows[0].id]);
  });

  it('the evidence tables have no hidden_at to set', async () => {
    const { rows } = await pool.query(
      `SELECT table_name FROM information_schema.columns
       WHERE column_name = 'hidden_at' AND table_name IN ('task_events','expenses','risk_log','tasks')`);
    expect(rows).toEqual([]);
  });
});
