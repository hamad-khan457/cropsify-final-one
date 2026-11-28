/**
 * The worker finishing a job (FR5.18, FR5.20, FR5.21).
 *
 * What must hold: the steps come from the server and unlock one at a time; the
 * photo comes on the final step, from the worker, with a GPS fix, checked
 * against the parcel; the worker's "done" is refused until both; the manager is
 * told who finished, when, on which task; the photo is proof the landowner can
 * open; and nobody else can tick another worker's steps.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

let owner; let manager; let worker; let otherWorker;
let parcelId;

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];
const INSIDE = { lat: 33.6000, lng: 73.0000 };
const OUTSIDE = { lat: 33.7000, lng: 73.1000 };
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(64, 3)]);

async function makeUser(role, name) {
  const email = `job-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`;
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`, [name, email, role]);
  const u = rows[0];
  return { id: u.id, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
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

/** A task for the manager with one job for [who], whose details are three sentences. */
async function newJob(who = worker, details = 'Open the canal gate. Water rows 1 to 4. Close the gate.') {
  const task = await as(owner).post('/api/v1/tasks', {
    parcelId, title: `Irrigate ${Math.random().toString(36).slice(2, 6)}`, priority: 'medium',
    assignedTo: manager.id,
  });
  const sub = await as(manager).post(`/api/v1/tasks/${task.body.data.task.id}/subtasks`,
    { title: 'Water the north block', details, assignedWorkerId: who.id });
  return { taskId: task.body.data.task.id, jobId: sub.body.data.subtask.id };
}

async function photo(who, where) {
  const r = request(app).post('/api/v1/attachments')
    .set('Authorization', `Bearer ${who.token}`)
    .field('kind', 'task_proof');
  if (where) r.field('lat', String(where.lat)).field('lng', String(where.lng));
  const res = await r.attach('file', JPEG, { filename: 'done.jpg', contentType: 'image/jpeg' });
  expect(res.status).toBe(201);
  return res.body.data.attachment.id;
}

const step = (who, jobId, n, lang) => as(who, lang).post(`/api/v1/tasks/subtasks/${jobId}/steps`, { step: n });
const mine = async (jobId) => (await as(worker).get('/api/v1/tasks/subtasks/mine'))
  .body.data.subtasks.find((s) => s.id === jobId);

beforeAll(async () => {
  owner = await makeUser('landowner', 'Owner job');
  manager = await makeUser('manager', 'Manager job');
  worker = await makeUser('worker', 'Asif Worker');
  otherWorker = await makeUser('worker', 'Other Worker');
  const p = await as(owner).post('/api/v1/parcels', { name: 'Job plot', coordinates: SQUARE });
  parcelId = p.body.data.parcel.id;
  await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
  for (const w of [worker, otherWorker]) {
    await pool.query(
      `INSERT INTO workers (parcel_id, registered_by, user_id, full_name, daily_wage_pkr)
       VALUES ($1, $2, $3, 'Worker', 1500)`, [parcelId, manager.id, w.id]);
  }
});

afterAll(async () => {
  for (const u of [owner, manager, worker, otherWorker]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

describe('the steps come from the server (FR5.18)', () => {
  it('splits the job into its sentences and starts at none done', async () => {
    const { jobId } = await newJob();
    const job = await mine(jobId);
    expect(job.steps).toEqual(['Open the canal gate.', 'Water rows 1 to 4.', 'Close the gate.']);
    expect(job.step_count).toBe(3);
    expect(job.steps_done).toBe(0);
    expect(job.has_proof).toBe(false);
    expect(job.ready_to_complete).toBe(false);
  });

  it('a job with no details is one step: the job itself', async () => {
    const { jobId } = await newJob(worker, '');
    expect((await mine(jobId)).steps).toEqual(['Water the north block']);
  });

  it('unlocks one step at a time — no skipping', async () => {
    const { jobId } = await newJob();
    const skipped = await step(worker, jobId, 2);
    expect(skipped.status).toBe(409);
    expect(skipped.body.code).toBe('STEP_LOCKED');
    expect(skipped.body.nextStep).toBe(1);

    expect((await step(worker, jobId, 1)).body.data.subtask.steps_done).toBe(1);
    expect((await step(worker, jobId, 3)).status).toBe(409);
    expect((await step(worker, jobId, 2)).body.data.subtask.steps_done).toBe(2);
  });

  it('ticking a step again is answered, not counted twice (a retried request)', async () => {
    const { jobId } = await newJob();
    await step(worker, jobId, 1);
    const again = await step(worker, jobId, 1);
    expect(again.status).toBe(200);
    expect(again.body.data.subtask.steps_done).toBe(1);
  });

  it('refuses a step the job does not have', async () => {
    const { jobId } = await newJob(worker, 'Only one step.');
    const res = await step(worker, jobId, 2);
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('step');
  });

  it('tells a worker in Urdu that a step is locked', async () => {
    const { jobId } = await newJob();
    const res = await step(worker, jobId, 3, 'ur');
    expect(res.body.message).toBe('پہلے پچھلے مراحل مکمل کریں');
  });

  it('another worker cannot tick someone else’s steps', async () => {
    const { jobId } = await newJob();
    expect((await step(otherWorker, jobId, 1)).status).toBe(404);
    expect((await mine(jobId)).steps_done).toBe(0);
  });
});

describe('the photo on the final step (FR5.20)', () => {
  it('is refused before every step is done', async () => {
    const { jobId } = await newJob();
    await step(worker, jobId, 1);
    const res = await as(worker).post(`/api/v1/tasks/subtasks/${jobId}/proof`,
      { attachmentId: await photo(worker, INSIDE) });
    expect(res.status).toBe(409);
    expect(res.body.code).toBe('STEPS_NOT_DONE');
  });

  it('is refused without a GPS fix', async () => {
    const { jobId } = await newJob(worker, 'One step.');
    await step(worker, jobId, 1);
    const res = await as(worker).post(`/api/v1/tasks/subtasks/${jobId}/proof`,
      { attachmentId: await photo(worker, null) });
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('attachmentId');
    expect((await mine(jobId)).has_proof).toBe(false);
  });

  it('must be the worker’s own upload', async () => {
    const { jobId } = await newJob(worker, 'One step.');
    await step(worker, jobId, 1);
    const res = await as(worker).post(`/api/v1/tasks/subtasks/${jobId}/proof`,
      { attachmentId: await photo(otherWorker, INSIDE) });
    expect(res.status).toBe(422);
  });

  it('records whether it was taken on the parcel', async () => {
    const inside = await newJob(worker, 'One step.');
    const outside = await newJob(worker, 'One step.');
    for (const [job, where] of [[inside, INSIDE], [outside, OUTSIDE]]) {
      await step(worker, job.jobId, 1);
      const res = await as(worker).post(`/api/v1/tasks/subtasks/${job.jobId}/proof`,
        { attachmentId: await photo(worker, where) });
      expect(res.status).toBe(200);
    }
    expect((await mine(inside.jobId)).proof_within_parcel).toBe(true);
    expect((await mine(outside.jobId)).proof_within_parcel).toBe(false);
  });
});

describe('completing the job (FR5.21)', () => {
  it('a bare tick is refused, saying what is missing, and nothing changes', async () => {
    const { jobId } = await newJob();
    const res = await as(worker).patch(`/api/v1/tasks/subtasks/${jobId}`, { isDone: true });
    expect(res.status).toBe(422);
    expect(res.body.errors.map((e) => e.field)).toEqual(['steps', 'proof']);
    expect((await mine(jobId)).is_done).toBe(false);
  });

  it('steps done but no photo is still refused', async () => {
    const { jobId } = await newJob(worker, 'One step.');
    await step(worker, jobId, 1);
    const res = await as(worker).patch(`/api/v1/tasks/subtasks/${jobId}`, { isDone: true });
    expect(res.status).toBe(422);
    expect(res.body.errors.map((e) => e.field)).toEqual(['proof']);
  });

  it('every step and the photo: done, the manager is told, and the landowner sees the photo', async () => {
    const { taskId, jobId } = await newJob();
    for (const n of [1, 2, 3]) expect((await step(worker, jobId, n)).status).toBe(200);
    const attachmentId = await photo(worker, INSIDE);
    const proof = await as(worker).post(`/api/v1/tasks/subtasks/${jobId}/proof`, { attachmentId });
    expect(proof.body.data.subtask.ready_to_complete).toBe(true);

    const done = await as(worker).patch(`/api/v1/tasks/subtasks/${jobId}`, { isDone: true });
    expect(done.status).toBe(200);
    expect(done.body.data.subtask.done_at).not.toBeNull();

    // Who, when and which task.
    const { rows: n } = await pool.query(
      `SELECT title, body, entity_type, entity_id FROM notifications
       WHERE user_id = $1 AND type = 'job_completed' AND entity_id = $2`, [manager.id, taskId]);
    expect(n).toHaveLength(1);
    expect(n[0].title).toBe('Asif Worker finished: Water the north block');
    expect(n[0].body).toMatch(/^Job plot · \d{2}:\d{2} PKT · photo attached$/);

    // The worker's photo is the task's proof: listed on it, and the landowner can open it.
    const detail = await as(owner).get(`/api/v1/tasks/${taskId}`);
    expect(detail.body.data.task.attachments.map((a) => a.id)).toContain(attachmentId);
    expect((await as(owner).get(`/api/v1/attachments/${attachmentId}/file`)).status).toBe(200);

    // And the history says what happened, in order.
    const actions = detail.body.data.task.events.map((e) => e.action);
    expect(actions.filter((a) => a === 'subtask_step_done')).toHaveLength(3);
    expect(actions.indexOf('proof_added')).toBeLessThan(actions.indexOf('subtask_completed'));
  });

  it('a finished job takes no more steps or photos', async () => {
    const { jobId } = await newJob(worker, 'One step.');
    await step(worker, jobId, 1);
    await as(worker).post(`/api/v1/tasks/subtasks/${jobId}/proof`, { attachmentId: await photo(worker, INSIDE) });
    await as(worker).patch(`/api/v1/tasks/subtasks/${jobId}`, { isDone: true });
    expect((await as(worker).post(`/api/v1/tasks/subtasks/${jobId}/proof`,
      { attachmentId: await photo(worker, INSIDE) })).status).toBe(409);
  });

  it('the manager may still mark a worker’s job done themselves', async () => {
    const { jobId } = await newJob();
    const res = await as(manager).patch(`/api/v1/tasks/subtasks/${jobId}`, { isDone: true });
    expect(res.status).toBe(200);
  });

  it('once the task is with the landowner, the worker can no longer change the job', async () => {
    const { taskId, jobId } = await newJob();
    await pool.query(`UPDATE tasks SET status = 'pending_review' WHERE id = $1`, [taskId]);
    expect((await step(worker, jobId, 1)).status).toBe(409);
  });
});
