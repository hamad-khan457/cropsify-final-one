/**
 * The worker's language (FR1.34): chosen once, kept on the account so it
 * follows them to another phone, and honoured by the server's own messages on
 * the paths a worker uses — check-in, check-out, marking a job done.
 *
 * The app never translates server text, so an Urdu-speaking worker only reads
 * Urdu from the server if the server writes it.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { hashPassword } = require('../src/utils/hash.utils');
const { signAccessToken } = require('../src/utils/jwt.utils');
const { localize } = require('../src/utils/i18n.utils');

const PASSWORD = 'Str0ngPassw0rd';
const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];
const INSIDE = { lat: 33.6000, lng: 73.0000 };

const users = [];
const uniq = () => `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;

async function makeUser(role) {
  const email = `i18n-${role}-${uniq()}@example.test`;
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1, $2, $3, $4, TRUE) RETURNING id, role, email`,
    [`${role} i18n`, email, await hashPassword(PASSWORD), role],
  );
  const u = rows[0];
  users.push(u.id);
  return { ...u, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u, lang) => {
  const auth = (r) => {
    r.set('Authorization', `Bearer ${u.token}`);
    if (lang) r.set('Accept-Language', lang);
    return r;
  };
  return {
    get: (p) => auth(request(app).get(p)),
    post: (p, b) => auth(request(app).post(p)).send(b),
    patch: (p, b) => auth(request(app).patch(p)).send(b),
  };
};

/**
 * A worker's job made ready the way FR5.18/FR5.20 require — every step in
 * order, then a photo with a GPS fix — so the worker's "done" is accepted.
 */
async function readyJob(w, subtaskId) {
  const auth = (r) => r.set('Authorization', `Bearer ${w.token}`);
  const job = (await auth(request(app).get('/api/v1/tasks/subtasks/mine'))).body.data.subtasks
    .find((s) => s.id === subtaskId);
  for (let n = 1; n <= job.step_count; n += 1) {
    await auth(request(app).post(`/api/v1/tasks/subtasks/${subtaskId}/steps`)).send({ step: n });
  }
  const up = await auth(request(app).post('/api/v1/attachments'))
    .field('kind', 'task_proof').field('lat', '33.6').field('lng', '73.0')
    .attach('file', Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(64, 3)]),
      { filename: 'done.jpg', contentType: 'image/jpeg' });
  await auth(request(app).post(`/api/v1/tasks/subtasks/${subtaskId}/proof`))
    .send({ attachmentId: up.body.data.attachment.id });
}

let owner; let manager; let worker; let parcelId;

beforeAll(async () => {
  owner = await makeUser('landowner');
  manager = await makeUser('manager');
  worker = await makeUser('worker');
  const p = await as(owner).post('/api/v1/parcels', { name: 'Urdu plot', coordinates: SQUARE });
  parcelId = p.body.data.parcel.id;
  await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
});

afterAll(async () => {
  if (users.length) await pool.query('DELETE FROM users WHERE id = ANY($1)', [users]);
  await pool.end();
});

describe('the language a user chose', () => {
  it('is null until chosen, so the app applies the role default', async () => {
    const u = await makeUser('worker');
    const me = await as(u).get('/api/v1/users/me');
    expect(me.status).toBe(200);
    expect(me.body.data.profile.lang).toBeNull();
  });

  it('is saved on the account and read back on /users/me', async () => {
    const u = await makeUser('worker');
    const res = await as(u).patch('/api/v1/users/me', { lang: 'en' });
    expect(res.status).toBe(200);
    expect(res.body.data.user.lang).toBe('en');
    expect((await as(u).get('/api/v1/users/me')).body.data.profile.lang).toBe('en');

    // Changing the name alone keeps the language.
    await as(u).patch('/api/v1/users/me', { fullName: 'Asif Ali' });
    expect((await as(u).get('/api/v1/users/me')).body.data.profile.lang).toBe('en');
  });

  it('comes back with a sign-in on a new phone', async () => {
    const u = await makeUser('worker');
    await as(u).patch('/api/v1/users/me', { lang: 'ur' });
    const res = await request(app).post('/api/v1/auth/login')
      .send({ identifier: u.email, password: PASSWORD, deviceName: 'Tecno Spark · Android 12' });
    expect(res.status).toBe(200);
    expect(res.body.data.user.lang).toBe('ur');
  });

  it('accepts only English or Urdu', async () => {
    const u = await makeUser('worker');
    const res = await as(u).patch('/api/v1/users/me', { lang: 'fr' });
    expect(res.status).toBe(422);
    expect(res.body.errors).toEqual([expect.objectContaining({ field: 'lang' })]);
  });
});

describe('server messages in Urdu', () => {
  it('translates only when Urdu is asked for ahead of English', () => {
    const req = (header) => ({
      get: () => header,
      acceptsLanguages: (...langs) => require('accepts')({ headers: { 'accept-language': header } })
        .languages(...langs),
    });
    expect(localize(req('ur'), 'Checked in')).toBe('حاضری لگ گئی');
    expect(localize(req('ur-PK,ur;q=0.9,en;q=0.5'), 'Checked in')).toBe('حاضری لگ گئی');
    expect(localize(req('en'), 'Checked in')).toBe('Checked in');
    expect(localize(req('en,ur;q=0.5'), 'Checked in')).toBe('Checked in');
    expect(localize(req(undefined), 'Checked in')).toBe('Checked in');
    // A line with no translation is sent as written, never dropped.
    expect(localize(req('ur'), 'Parcel created')).toBe('Parcel created');
  });

  it('a worker on no farm is told why in Urdu, and in English without the header', async () => {
    const ur = await as(worker, 'ur').post('/api/v1/workers/attendance/check-in', INSIDE);
    expect(ur.status).toBe(404);
    expect(ur.body.message).toMatch(/رجسٹر نہیں/);

    const en = await as(worker).post('/api/v1/workers/attendance/check-in', INSIDE);
    expect(en.body.message).toBe('No worker record not found');
  });

  it('field errors on check-in come back in Urdu with their field intact', async () => {
    const res = await as(worker, 'ur').post('/api/v1/workers/attendance/check-in', { lat: 200, lng: 73 });
    expect(res.status).toBe(422);
    expect(res.body.message).toBe('معلومات درست نہیں');
    expect(res.body.errors).toEqual([{ field: 'lat', message: 'جی پی ایس مقام درست نہیں' }]);
  });

  it('check-in, check-out and marking a job done answer in Urdu', async () => {
    const reg = await as(manager).post('/api/v1/workers', {
      parcelId, userId: worker.id, fullName: 'Abdul Rehman', phone: `030${String(Date.now()).slice(-8)}`,
      skill: 'Field hand', dailyWagePkr: 900,
    });
    expect(reg.status).toBe(201);

    const inRes = await as(worker, 'ur').post('/api/v1/workers/attendance/check-in', INSIDE);
    expect(inRes.status).toBe(201);
    expect(inRes.body.message).toBe('حاضری لگ گئی');

    const outRes = await as(worker, 'ur').post('/api/v1/workers/attendance/check-out', {});
    expect(outRes.status).toBe(200);
    expect(outRes.body.message).toBe('چھٹی ہو گئی');

    const again = await as(worker, 'ur').post('/api/v1/workers/attendance/check-out', {});
    expect(again.status).toBe(422);
    expect(again.body.message).toBe('آج آپ نے حاضری نہیں لگائی، یا چھٹی پہلے ہی ہو چکی ہے');

    const task = await as(owner).post('/api/v1/tasks', {
      parcelId, title: 'Weed row 4', priority: 'medium', assignedTo: manager.id,
    });
    const sub = await as(manager).post(`/api/v1/tasks/${task.body.data.task.id}/subtasks`,
      { title: 'Pull the weeds by hand', assignedWorkerId: worker.id });
    expect(sub.status).toBe(201);

    await readyJob(worker, sub.body.data.subtask.id);
    const done = await as(worker, 'ur').patch(`/api/v1/tasks/subtasks/${sub.body.data.subtask.id}`,
      { isDone: true });
    expect(done.status).toBe(200);
    expect(done.body.message).toBe('کام محفوظ ہو گیا');

    // A worker may not rewrite the instruction, and is told so in Urdu.
    const rewrite = await as(worker, 'ur').patch(`/api/v1/tasks/subtasks/${sub.body.data.subtask.id}`,
      { title: 'Something else' });
    expect(rewrite.status).toBe(403);
    expect(rewrite.body.message).toBe('آپ صرف کام کو مکمل یا نامکمل کر سکتے ہیں');

    // The manager's own request, without the header, stays English.
    const mgr = await as(manager).patch(`/api/v1/tasks/subtasks/${sub.body.data.subtask.id}`,
      { isDone: false });
    expect(mgr.body.message).toBe('Subtask updated');
  });
});
