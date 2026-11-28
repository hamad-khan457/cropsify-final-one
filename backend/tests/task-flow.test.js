/**
 * One task, start to finish, the way the app drives it.
 *
 *   landowner creates and edits it → manager splits it into subtasks for workers
 *   → workers tick them off → manager photographs the work, replaces a bad photo
 *   → submits (never having pressed "start") → landowner sees the photos, sends it
 *   back → manager redoes and resubmits → landowner approves.
 *
 * Plus the edges of that path: who a subtask may go to, a worker who signs up
 * after the manager registered them, and when a task may be deleted.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const { hashPassword } = require('../src/utils/hash.utils');

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(48, 7)]);
const PASSWORD = 'Str0ngPassw0rd';
const tag = () => `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
const phone = () => `03${String(Date.now()).slice(-6)}${Math.floor(Math.random() * 900 + 100)}`;

const users = [];
let owner; let manager; let stranger; let outsiderWorker; let parcelId;

async function makeUser(role, extra = {}) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, phone, password_hash, role, is_verified)
     VALUES ($1,$2,$3,$4,$5,TRUE) RETURNING id, role, email, phone`,
    [extra.name || `${role} flow`, `flow-${role}-${tag()}@example.test`, extra.phone || null,
     await hashPassword(PASSWORD), role],
  );
  const u = rows[0];
  users.push(u.id);
  return { ...u, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:   (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post:  (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  patch: (p, b) => request(app).patch(p).set('Authorization', `Bearer ${u.token}`).send(b),
  del:   (p) => request(app).delete(p).set('Authorization', `Bearer ${u.token}`),
});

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

async function photo(user) {
  const res = await request(app).post('/api/v1/attachments')
    .set('Authorization', `Bearer ${user.token}`)
    .field('kind', 'task_proof')
    .attach('file', JPEG, { filename: 'work.jpg', contentType: 'image/jpeg' });
  return res.body.data.attachment.id;
}

async function attach(user, taskId) {
  const id = await photo(user);
  const res = await as(user).post(`/api/v1/tasks/${taskId}/attachments`, { attachmentId: id });
  expect(res.status).toBe(201);
  return id;
}

const detail = async (user, id) => (await as(user).get(`/api/v1/tasks/${id}`)).body.data.task;

async function notified(userId, type) {
  const { rows } = await pool.query(
    'SELECT title FROM notifications WHERE user_id = $1 AND type = $2 ORDER BY created_at DESC',
    [userId, type],
  );
  return rows.map((r) => r.title);
}

beforeAll(async () => {
  await pool.query('SELECT postgis_version()');
  owner = await makeUser('landowner');
  stranger = await makeUser('landowner');
  manager = await makeUser('manager');
  outsiderWorker = await makeUser('worker', { phone: phone() });

  const p = await as(owner).post('/api/v1/parcels', { name: 'Flow plot', coordinates: SQUARE });
  parcelId = p.body.data.parcel.id;
  await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
});

afterAll(async () => {
  if (parcelId) await pool.query('DELETE FROM parcels WHERE id = $1', [parcelId]);
  await pool.query('DELETE FROM users WHERE id = ANY($1)', [users]);
  await pool.end();
});

describe('a worker registered before they had an account', () => {
  it('is linked when they sign in, and can then be given a subtask', async () => {
    const number = phone();
    const reg = await as(manager).post('/api/v1/workers', {
      parcelId, fullName: 'Rafiq', phone: number, skill: 'Sprayer', dailyWagePkr: 1000,
    });
    expect(reg.status).toBe(201);
    expect(reg.body.data.worker.user_id).toBeNull();

    // The worker signs up later with that number, then signs in.
    const account = await makeUser('worker', { phone: number, name: 'Rafiq' });
    const login = await request(app).post('/api/v1/auth/login')
      .send({ identifier: number, password: PASSWORD });
    expect(login.status).toBe(200);

    const { rows } = await pool.query('SELECT user_id FROM workers WHERE id = $1',
      [reg.body.data.worker.id]);
    expect(rows[0].user_id).toBe(account.id);
  });
});

describe('the whole task, start to finish', () => {
  let workerA; let workerB; let taskId;

  beforeAll(async () => {
    for (const name of ['Asif', 'Bilal']) {
      const number = phone();
      const account = await makeUser('worker', { phone: number, name });
      await as(manager).post('/api/v1/workers', {
        parcelId, fullName: name, phone: number, skill: 'Field hand', dailyWagePkr: 900,
      });
      if (name === 'Asif') workerA = account; else workerB = account;
    }
  });

  it('1. the landowner creates it, and both sides list it', async () => {
    const res = await as(owner).post('/api/v1/tasks', {
      parcelId, title: 'Apply potassium', instructions: 'Over the whole field',
      priority: 'high', assignedTo: manager.id,
    });
    expect(res.status).toBe(201);
    taskId = res.body.data.task.id;
    expect(res.body.data.task.status).toBe('pending');

    for (const u of [owner, manager]) {
      const list = await as(u).get('/api/v1/tasks');
      expect(list.body.data.tasks.map((t) => t.id)).toContain(taskId);
    }
    expect(await notified(manager.id, 'task_assigned')).toContain('New task: Apply potassium');
  });

  it('2. the landowner edits it before work starts, and the manager is told', async () => {
    const res = await as(owner).patch(`/api/v1/tasks/${taskId}`,
      { instructions: 'Over the whole field, 1 bag per acre' });
    expect(res.status).toBe(200);
    expect((await detail(owner, taskId)).instructions).toBe('Over the whole field, 1 bag per acre');
    expect(await notified(manager.id, 'task_updated')).toContain('Task updated: Apply potassium');
  });

  it('3. the manager gives subtasks to workers of the parcel - and only to them', async () => {
    const first = await as(manager).post(`/api/v1/tasks/${taskId}/subtasks`,
      { title: 'Buy potassium', assignedWorkerId: workerA.id });
    expect(first.status).toBe(201);
    expect(await notified(workerA.id, 'task_assigned')).toContain('New job: Buy potassium');

    // Created unassigned, then handed to a worker from the row.
    const second = await as(manager).post(`/api/v1/tasks/${taskId}/subtasks`,
      { title: 'Spread it over the field' });
    const handed = await as(manager).patch(`/api/v1/tasks/subtasks/${second.body.data.subtask.id}`,
      { assignedWorkerId: workerB.id });
    expect(handed.status).toBe(200);
    expect(await notified(workerB.id, 'task_assigned')).toContain('New job: Spread it over the field');

    // A worker who is not on this parcel, and a manager, are refused.
    for (const who of [outsiderWorker.id, manager.id]) {
      const refused = await as(manager).post(`/api/v1/tasks/${taskId}/subtasks`,
        { title: 'Not theirs', assignedWorkerId: who });
      expect(refused.status).toBe(422);
      expect(refused.body.errors).toEqual([expect.objectContaining({ field: 'assignedWorkerId' })]);
    }

    const subtasks = (await detail(owner, taskId)).subtasks;
    expect(subtasks.map((s) => [s.title, s.assigned_worker_name]))
      .toEqual([['Buy potassium', 'Asif'], ['Spread it over the field', 'Bilal']]);
  });

  it('4. each worker sees and ticks off only their own job', async () => {
    for (const w of [workerA, workerB]) {
      const mine = (await as(w).get('/api/v1/tasks/subtasks/mine')).body.data.subtasks
        .filter((s) => s.task_id === taskId);
      expect(mine).toHaveLength(1);
      await readyJob(w, mine[0].id);
      expect((await as(w).patch(`/api/v1/tasks/subtasks/${mine[0].id}`, { isDone: true })).status)
        .toBe(200);
    }
    expect((await detail(owner, taskId)).subtasks.every((s) => s.is_done)).toBe(true);
  });

  // The photos the two workers took when they finished their jobs (FR5.20).
  let workerPhotoIds = [];
  const managerPhotos = async () => (await detail(manager, taskId)).attachments
    .filter((a) => !workerPhotoIds.includes(a.id));

  it('5. the manager photographs the work and replaces a bad photo', async () => {
    // Each worker's job photo is already on the task as proof.
    workerPhotoIds = (await detail(manager, taskId)).attachments.map((a) => a.id);
    expect(workerPhotoIds).toHaveLength(2);
    // It is the worker's evidence: the manager cannot take it off.
    expect((await as(manager).del(`/api/v1/tasks/${taskId}/attachments/${workerPhotoIds[0]}`)).status)
      .toBe(404);

    const blurred = await attach(manager, taskId);
    await attach(manager, taskId);
    expect(await managerPhotos()).toHaveLength(2);

    // Nobody else can take the manager's photo off the task.
    expect((await as(owner).del(`/api/v1/tasks/${taskId}/attachments/${blurred}`)).status).toBe(404);

    const removed = await as(manager).del(`/api/v1/tasks/${taskId}/attachments/${blurred}`);
    expect(removed.status).toBe(200);
    expect(removed.body.data.task.attachments.map((a) => a.id)).not.toContain(blurred);
    const { rows } = await pool.query('SELECT 1 FROM attachments WHERE id = $1', [blurred]);
    expect(rows).toHaveLength(0); // the file went with it

    await attach(manager, taskId);
    expect(await managerPhotos()).toHaveLength(2);
  });

  it('6. the landowner can open the photos; a stranger cannot', async () => {
    const photos = (await detail(owner, taskId)).attachments;
    for (const p of photos) {
      const file = await as(owner).get(`/api/v1/attachments/${p.id}/file`);
      expect(file.status).toBe(200);
      expect(file.headers['content-type']).toMatch(/image\/jpeg/);
    }
    expect((await as(stranger).get(`/api/v1/attachments/${photos[0].id}/file`)).status).toBe(404);
  });

  it('7. the manager submits a task that was never started, and the log says so', async () => {
    expect((await detail(manager, taskId)).status).toBe('pending');
    const res = await as(manager).post(`/api/v1/tasks/${taskId}/submit`, { note: 'All done' });
    expect(res.status).toBe(200);
    expect(res.body.data.task.status).toBe('pending_review');

    const actions = (await detail(owner, taskId)).events.map((e) => [e.action, e.to_status]);
    expect(actions).toEqual(expect.arrayContaining([
      ['status_changed', 'in_progress'], ['submitted', 'pending_review'],
    ]));
    expect(await notified(owner.id, 'task_submitted')).toContain('Ready for review: Apply potassium');
  });

  it('8. under review, the photos are frozen and the task cannot be deleted', async () => {
    const [first] = (await detail(manager, taskId)).attachments;
    expect((await as(manager).del(`/api/v1/tasks/${taskId}/attachments/${first.id}`)).status)
      .toBe(422);
    expect((await as(owner).del(`/api/v1/tasks/${taskId}`)).status).toBe(409);
  });

  it('9. the landowner sends it back; the manager redoes it and submits again', async () => {
    const back = await as(owner).post(`/api/v1/tasks/${taskId}/reject`,
      { reason: 'The north corner was missed' });
    expect(back.status).toBe(200);
    expect(back.body.data.task.status).toBe('needs_redo');
    expect(await notified(manager.id, 'task_rejected')).toContain('Needs redoing: Apply potassium');

    // Photos can change again while it is back with the manager.
    const [old] = await managerPhotos();
    expect((await as(manager).del(`/api/v1/tasks/${taskId}/attachments/${old.id}`)).status).toBe(200);
    await attach(manager, taskId);

    const again = await as(manager).post(`/api/v1/tasks/${taskId}/submit`, {});
    expect(again.status).toBe(200);
    expect(again.body.data.task.status).toBe('pending_review');
  });

  it('10. the landowner approves, and the task is closed for good', async () => {
    const res = await as(owner).post(`/api/v1/tasks/${taskId}/approve`, {});
    expect(res.status).toBe(200);
    expect(res.body.data.task.status).toBe('approved');
    expect(await notified(manager.id, 'task_approved')).toContain('Approved: Apply potassium');

    const [p] = await managerPhotos();
    expect((await as(manager).del(`/api/v1/tasks/${taskId}/attachments/${p.id}`)).status).toBe(422);
    expect((await as(owner).patch(`/api/v1/tasks/${taskId}`, { title: 'Changed' })).status).toBe(422);
    expect((await as(owner).del(`/api/v1/tasks/${taskId}`)).status).toBe(409);
  });
});

describe('deleting and cancelling', () => {
  const create = (body = {}) => as(owner).post('/api/v1/tasks',
    { parcelId, title: 'Mow the bund', assignedTo: manager.id, ...body });

  it('deletes a task nobody has worked on, and tells the manager', async () => {
    const id = (await create()).body.data.task.id;
    expect((await as(manager).del(`/api/v1/tasks/${id}`)).status).toBe(403);

    const res = await as(owner).del(`/api/v1/tasks/${id}`);
    expect(res.status).toBe(200);
    expect((await as(owner).get(`/api/v1/tasks/${id}`)).status).toBe(404);
    expect(await notified(manager.id, 'task_cancelled')).toContain('Task removed: Mow the bund');
  });

  it('refuses to delete once work is recorded, but cancels it, keeping the history', async () => {
    const id = (await create({ title: 'Clean the channel' })).body.data.task.id;
    await attach(manager, id);
    expect((await as(owner).del(`/api/v1/tasks/${id}`)).status).toBe(409);

    const cancelled = await as(owner).patch(`/api/v1/tasks/${id}/status`, { status: 'cancelled' });
    expect(cancelled.status).toBe(200);
    expect((await detail(owner, id)).events.length).toBeGreaterThan(1);
    expect(await notified(manager.id, 'task_cancelled')).toContain('Task cancelled: Clean the channel');
  });

  it('never deletes a task the system raised', async () => {
    const { rows } = await pool.query(
      `INSERT INTO tasks (parcel_id, created_by, assigned_to, title, source)
       VALUES ($1, NULL, $2, 'Inspect stressed patch', 'satellite') RETURNING id`,
      [parcelId, manager.id],
    );
    expect((await as(owner).del(`/api/v1/tasks/${rows[0].id}`)).status).toBe(422);
  });
});
