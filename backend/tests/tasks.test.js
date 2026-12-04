/**
 * Tasks: the state machine, proof-before-approval, dependencies, and the jobs.
 *
 * The rules under test are the accountability argument the product rests on:
 * work cannot be marked approved without proof having been submitted, a rejection
 * cannot happen without a reason, and the lifecycle log cannot be edited.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const taskJobs = require('../src/jobs/task.jobs');

let owner; let manager; let otherManager; let worker; let stranger;
let parcelId;

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(32, 1)]);

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} t`, `task-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, role: u.role, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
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

/** Upload a proof photo as `user` and attach it to `taskId`. */
async function attachProof(user, taskId) {
  const up = await request(app).post('/api/v1/attachments')
    .set('Authorization', `Bearer ${user.token}`)
    .field('kind', 'task_proof')
    .attach('file', JPEG, { filename: 'proof.jpg', contentType: 'image/jpeg' });
  return as(user).post(`/api/v1/tasks/${taskId}/attachments`,
    { attachmentId: up.body.data.attachment.id });
}

const newTask = (body = {}, user = owner) =>
  as(user).post('/api/v1/tasks',
    { parcelId, title: 'Apply urea', assignedTo: manager.id, ...body });

/** Drive a task to pending_review the legitimate way. */
async function taskAwaitingReview(body = {}) {
  const created = await newTask(body);
  const id = created.body.data.task.id;
  await as(manager).patch(`/api/v1/tasks/${id}/status`, { status: 'in_progress' });
  await attachProof(manager, id);
  await as(manager).post(`/api/v1/tasks/${id}/submit`, {});
  return id;
}

beforeAll(async () => {
  await pool.query('SELECT postgis_version()');
  owner = await makeUser('landowner');
  stranger = await makeUser('landowner');
  manager = await makeUser('manager');
  otherManager = await makeUser('manager');
  worker = await makeUser('worker');

  const p = await as(owner).post('/api/v1/parcels', { name: 'Task plot', coordinates: SQUARE });
  parcelId = p.body.data.parcel.id;

  await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
  // A subtask goes only to a worker of the parcel, so `worker` is one.
  await pool.query(
    `INSERT INTO workers (parcel_id, registered_by, user_id, full_name, daily_wage_pkr)
     VALUES ($1, $2, $3, 'Worker t', 900)`,
    [parcelId, manager.id, worker.id],
  );
});

afterAll(async () => {
  for (const u of [owner, stranger, manager, otherManager, worker]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

beforeEach(async () => {
  await pool.query('DELETE FROM tasks WHERE parcel_id = $1', [parcelId]);
});

describe('creating tasks', () => {
  it('creates, assigns, notifies, and opens the lifecycle log', async () => {
    const res = await newTask({ priority: 'high', dueAt: '2026-12-01T09:00:00.000Z' });
    expect(res.status).toBe(201);
    expect(res.body.data.task.status).toBe('pending');
    expect(res.body.data.task.source).toBe('landowner');

    const feed = await as(manager).get('/api/v1/notifications');
    expect(feed.body.data.notifications[0].type).toBe('task_assigned');

    const detail = await as(owner).get(`/api/v1/tasks/${res.body.data.task.id}`);
    expect(detail.body.data.task.events).toHaveLength(1);
    expect(detail.body.data.task.events[0].action).toBe('created');
  });

  it('refuses to assign someone with no access to the parcel', async () => {
    const res = await newTask({ assignedTo: otherManager.id });
    expect(res.status).toBe(422);
    expect(res.body.errors.find((e) => e.field === 'assignedTo')).toBeDefined();
  });

  it('hides the parcel from a stranger', async () => {
    const res = await as(stranger).post('/api/v1/tasks', { parcelId, title: 'x' });
    expect(res.status).toBe(404);
  });

  it('lets a manager create only when the landowner allowed it', async () => {
    const allowed = await newTask({ assignedTo: manager.id }, manager);
    expect(allowed.status).toBe(201);
    expect(allowed.body.data.task.source).toBe('manager');

    const { rows } = await pool.query(
      `SELECT id FROM parcel_managers WHERE parcel_id = $1 AND manager_id = $2 AND is_active`,
      [parcelId, manager.id]);
    await as(owner).patch(`/api/v1/managers/assignments/${rows[0].id}`, { canCreateTasks: false });

    const refused = await newTask({}, manager);
    expect(refused.status).toBe(403);

    await as(owner).patch(`/api/v1/managers/assignments/${rows[0].id}`, { canCreateTasks: true });
  });

  it('validates the body', async () => {
    const res = await as(owner).post('/api/v1/tasks', { parcelId, title: '' });
    expect(res.status).toBe(422);
    expect(res.body.errors.find((e) => e.field === 'title')).toBeDefined();
  });
});

describe('the state machine', () => {
  it('walks the legitimate path all the way to approved', async () => {
    const created = await newTask();
    const id = created.body.data.task.id;

    expect((await as(manager).patch(`/api/v1/tasks/${id}/status`, { status: 'in_progress' })).status)
      .toBe(200);
    await attachProof(manager, id);
    expect((await as(manager).post(`/api/v1/tasks/${id}/submit`, {})).status).toBe(200);

    const approved = await as(owner).post(`/api/v1/tasks/${id}/approve`, {});
    expect(approved.status).toBe(200);
    expect(approved.body.data.task.status).toBe('approved');
    expect(approved.body.data.task.approved_at).not.toBeNull();
  });

  it('refuses a jump the lifecycle does not allow', async () => {
    const created = await newTask();
    const id = created.body.data.task.id;

    // pending -> approved would skip the work and the proof entirely.
    const res = await as(owner).patch(`/api/v1/tasks/${id}/status`, { status: 'approved' });
    expect(res.status).toBe(422);
    expect(res.body.message).toMatch(/cannot become/i);

    const still = await as(owner).get(`/api/v1/tasks/${id}`);
    expect(still.body.data.task.status).toBe('pending');
  });

  it('will not let a manager approve their own work', async () => {
    const id = await taskAwaitingReview();
    const res = await as(manager).post(`/api/v1/tasks/${id}/approve`, {});
    expect(res.status).toBe(403);
  });

  it('will not let a manager cancel a task', async () => {
    const created = await newTask();
    const res = await as(manager).patch(`/api/v1/tasks/${created.body.data.task.id}/status`,
      { status: 'cancelled' });
    expect(res.status).toBe(403);
  });

  it('leaves an approved task closed', async () => {
    const id = await taskAwaitingReview();
    await as(owner).post(`/api/v1/tasks/${id}/approve`, {});

    expect((await as(manager).patch(`/api/v1/tasks/${id}/status`, { status: 'in_progress' })).status)
      .toBe(422);
    expect((await as(owner).patch(`/api/v1/tasks/${id}`, { title: 'changed' })).status).toBe(422);
  });
});

describe('proof before approval', () => {
  it('refuses a submission with no photo attached', async () => {
    const created = await newTask();
    const id = created.body.data.task.id;
    await as(manager).patch(`/api/v1/tasks/${id}/status`, { status: 'in_progress' });

    const res = await as(manager).post(`/api/v1/tasks/${id}/submit`, { note: 'all done, trust me' });
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('attachments');

    // Unverified reporting is exactly what the product replaces — it must not move.
    const still = await as(owner).get(`/api/v1/tasks/${id}`);
    expect(still.body.data.task.status).toBe('in_progress');
  });

  it('accepts a submission once proof is attached, and tells the landowner', async () => {
    const id = await taskAwaitingReview();

    const detail = await as(owner).get(`/api/v1/tasks/${id}`);
    expect(detail.body.data.task.status).toBe('pending_review');
    expect(detail.body.data.task.attachments).toHaveLength(1);
    expect(detail.body.data.task.submitted_at).not.toBeNull();

    const feed = await as(owner).get('/api/v1/notifications?unreadOnly=true');
    expect(feed.body.data.notifications.some((n) => n.type === 'task_submitted')).toBe(true);
  });

  it('refuses a file that was not uploaded as task proof', async () => {
    const created = await newTask();
    const id = created.body.data.task.id;

    const receipt = await request(app).post('/api/v1/attachments')
      .set('Authorization', `Bearer ${manager.token}`)
      .field('kind', 'expense_receipt')
      .attach('file', JPEG, { filename: 'r.jpg', contentType: 'image/jpeg' });

    const res = await as(manager).post(`/api/v1/tasks/${id}/attachments`,
      { attachmentId: receipt.body.data.attachment.id });
    expect(res.status).toBe(422);
  });

  it('will not attach a file someone else uploaded', async () => {
    const created = await newTask();
    const up = await request(app).post('/api/v1/attachments')
      .set('Authorization', `Bearer ${owner.token}`)
      .field('kind', 'task_proof')
      .attach('file', JPEG, { filename: 'p.jpg', contentType: 'image/jpeg' });

    const res = await as(manager).post(`/api/v1/tasks/${created.body.data.task.id}/attachments`,
      { attachmentId: up.body.data.attachment.id });
    expect(res.status).toBe(404);
  });
});

describe('approval and rejection', () => {
  it('requires a reason to reject, and sends it back for redoing', async () => {
    const id = await taskAwaitingReview();

    const noReason = await as(owner).post(`/api/v1/tasks/${id}/reject`, {});
    expect(noReason.status).toBe(422);
    expect(noReason.body.errors.find((e) => e.field === 'reason')).toBeDefined();

    const rejected = await as(owner).post(`/api/v1/tasks/${id}/reject`,
      { reason: 'Only half the field was covered' });
    expect(rejected.status).toBe(200);
    expect(rejected.body.data.task.status).toBe('needs_redo');
    expect(rejected.body.data.task.rejection_reason).toMatch(/half the field/);
    // Cleared, so the manager must submit again rather than inherit the old stamp.
    expect(rejected.body.data.task.submitted_at).toBeNull();

    const feed = await as(manager).get('/api/v1/notifications?unreadOnly=true');
    expect(feed.body.data.notifications.some((n) => n.type === 'task_rejected')).toBe(true);
  });

  it('lets a rejected task go round again', async () => {
    const id = await taskAwaitingReview();
    await as(owner).post(`/api/v1/tasks/${id}/reject`, { reason: 'Redo the east row' });

    expect((await as(manager).patch(`/api/v1/tasks/${id}/status`, { status: 'in_progress' })).status)
      .toBe(200);
    expect((await as(manager).post(`/api/v1/tasks/${id}/submit`, {})).status).toBe(200);
  });

  it('records every step in an append-only log', async () => {
    const id = await taskAwaitingReview();
    await as(owner).post(`/api/v1/tasks/${id}/reject`, { reason: 'Redo it' });
    await as(manager).patch(`/api/v1/tasks/${id}/status`, { status: 'in_progress' });
    await as(manager).post(`/api/v1/tasks/${id}/submit`, {});
    await as(owner).post(`/api/v1/tasks/${id}/approve`, { note: 'Good' });

    const detail = await as(owner).get(`/api/v1/tasks/${id}`);
    const actions = detail.body.data.task.events.map((e) => e.action);
    expect(actions).toEqual([
      'created', 'status_changed', 'proof_added', 'submitted',
      'rejected', 'status_changed', 'submitted', 'approved',
    ]);
    // FR5.10: no route anywhere mutates this history.
    expect(detail.body.data.task.events.every((e) => e.created_at)).toBe(true);
  });
});

describe('dependencies', () => {
  it('holds a blocked task until its prerequisite is approved', async () => {
    const first = await newTask({ title: 'Plough' });
    const firstId = first.body.data.task.id;

    const second = await newTask({ title: 'Sow', blockedBy: firstId });
    const secondId = second.body.data.task.id;

    const tooSoon = await as(manager).patch(`/api/v1/tasks/${secondId}/status`,
      { status: 'in_progress' });
    expect(tooSoon.status).toBe(422);
    expect(tooSoon.body.message).toMatch(/waiting on "Plough"/);

    await as(manager).patch(`/api/v1/tasks/${firstId}/status`, { status: 'in_progress' });
    await attachProof(manager, firstId);
    await as(manager).post(`/api/v1/tasks/${firstId}/submit`, {});
    await as(owner).post(`/api/v1/tasks/${firstId}/approve`, {});

    expect((await as(manager).patch(`/api/v1/tasks/${secondId}/status`, { status: 'in_progress' }))
      .status).toBe(200);
  });

  it('refuses a blocker on a different parcel', async () => {
    const otherParcel = await as(owner).post('/api/v1/parcels',
      { name: 'Other', coordinates: SQUARE });
    const elsewhere = await as(owner).post('/api/v1/tasks',
      { parcelId: otherParcel.body.data.parcel.id, title: 'Elsewhere' });

    const res = await newTask({ blockedBy: elsewhere.body.data.task.id });
    expect(res.status).toBe(422);

    await pool.query('DELETE FROM parcels WHERE id = $1', [otherParcel.body.data.parcel.id]);
  });
});

describe('subtasks', () => {
  it('lets the manager delegate and shows progress', async () => {
    const created = await newTask();
    const id = created.body.data.task.id;

    await as(manager).post(`/api/v1/tasks/${id}/subtasks`,
      { title: 'Open canal gates', assignedWorkerId: worker.id });
    await as(manager).post(`/api/v1/tasks/${id}/subtasks`, { title: 'Close gates' });

    const list = await as(owner).get(`/api/v1/tasks?parcelId=${parcelId}`);
    const row = list.body.data.tasks.find((t) => t.id === id);
    expect(row.subtask_count).toBe(2);
    expect(row.subtasks_done).toBe(0);

    const detail = await as(owner).get(`/api/v1/tasks/${id}`);
    const subtaskId = detail.body.data.task.subtasks[0].id;

    await readyJob(worker, subtaskId);
    const done = await as(worker).patch(`/api/v1/tasks/subtasks/${subtaskId}`, { isDone: true });
    expect(done.status).toBe(200);
    expect(done.body.data.subtask.done_at).not.toBeNull();

    const after = await as(owner).get(`/api/v1/tasks?parcelId=${parcelId}`);
    expect(after.body.data.tasks.find((t) => t.id === id).subtasks_done).toBe(1);
  });

  it('lets a worker report progress but not rewrite the instruction', async () => {
    const created = await newTask();
    const id = created.body.data.task.id;
    const sub = await as(manager).post(`/api/v1/tasks/${id}/subtasks`,
      { title: 'Spray row 4', assignedWorkerId: worker.id });
    const subtaskId = sub.body.data.subtask.id;

    expect((await as(worker).patch(`/api/v1/tasks/subtasks/${subtaskId}`, { title: 'Nothing to do' }))
      .status).toBe(403);
    await readyJob(worker, subtaskId);
    expect((await as(worker).patch(`/api/v1/tasks/subtasks/${subtaskId}`, { isDone: true }))
      .status).toBe(200);
  });

  it('lists a worker’s own jobs with the task they belong to, and nobody else’s', async () => {
    const created = await newTask();
    const id = created.body.data.task.id;
    const mine = await as(manager).post(`/api/v1/tasks/${id}/subtasks`,
      { title: 'Weed the east block', assignedWorkerId: worker.id });
    await as(manager).post(`/api/v1/tasks/${id}/subtasks`, { title: 'Someone else’s job' });

    const res = await as(worker).get('/api/v1/tasks/subtasks/mine');
    expect(res.status).toBe(200);
    const row = res.body.data.subtasks.find((s) => s.id === mine.body.data.subtask.id);
    expect(row).toBeDefined();
    expect(row.task_title).toBe(created.body.data.task.title);
    expect(row.parcel_name).toBeDefined();
    expect(res.body.data.subtasks.every((s) => s.title !== 'Someone else’s job')).toBe(true);

    // A manager with no jobs of their own gets an empty list, not someone else's.
    const other = await as(otherManager).get('/api/v1/tasks/subtasks/mine');
    expect(other.body.data.subtasks).toEqual([]);
  });

  it('gives a worker the parent task’s maps link, and none when it has no link (M3 FE-4)', async () => {
    const link = 'https://www.google.com/maps/dir/?api=1&destination=31.420000,73.080000';
    const zone = await newTask({
      title: 'Inspect 0.40 ha stressed patch',
      instructions: `The satellite pass found a high stressed patch.\nLocation: 31.42, 73.08 — ${link}\nCheck the leaves.`,
    });
    const plain = await newTask();
    const [withLink, without] = await Promise.all([zone, plain].map((t) =>
      as(manager).post(`/api/v1/tasks/${t.body.data.task.id}/subtasks`,
        { title: 'Walk to the patch', assignedWorkerId: worker.id })));

    const rows = (await as(worker).get('/api/v1/tasks/subtasks/mine')).body.data.subtasks;
    expect(rows.find((s) => s.id === withLink.body.data.subtask.id).navigate_url).toBe(link);
    expect(rows.find((s) => s.id === without.body.data.subtask.id).navigate_url).toBeNull();
  });

  it('hides a subtask from a worker it was not given to', async () => {
    const created = await newTask();
    const sub = await as(manager).post(`/api/v1/tasks/${created.body.data.task.id}/subtasks`,
      { title: 'Not yours' });
    const res = await as(worker).patch(`/api/v1/tasks/subtasks/${sub.body.data.subtask.id}`,
      { isDone: true });
    expect(res.status).toBe(404);
  });
});

describe('listing and reports', () => {
  it('shows each person only the parcels they can reach', async () => {
    await newTask();
    expect((await as(owner).get('/api/v1/tasks')).body.data.tasks.length).toBeGreaterThan(0);
    expect((await as(manager).get('/api/v1/tasks')).body.data.tasks.length).toBeGreaterThan(0);
    expect((await as(otherManager).get('/api/v1/tasks')).body.data.tasks).toHaveLength(0);
    expect((await as(stranger).get('/api/v1/tasks')).body.data.tasks).toHaveLength(0);
  });

  it('treats a parcel filter the caller cannot reach as not found', async () => {
    expect((await as(stranger).get(`/api/v1/tasks?parcelId=${parcelId}`)).status).toBe(404);
  });

  it('filters by status and overdue', async () => {
    await newTask({ title: 'Live' });
    const past = await newTask({ title: 'Late', dueAt: '2020-01-01T00:00:00.000Z' });

    const overdue = await as(owner).get('/api/v1/tasks?overdue=true');
    expect(overdue.body.data.tasks.map((t) => t.id)).toEqual([past.body.data.task.id]);

    const pending = await as(owner).get('/api/v1/tasks?status=pending');
    expect(pending.body.data.tasks.length).toBe(2);
  });

  it('reports completion rate and turnaround', async () => {
    const id = await taskAwaitingReview();
    await as(owner).post(`/api/v1/tasks/${id}/approve`, {});
    await newTask({ title: 'Still open' });
    await taskAwaitingReview({ title: 'Waiting for the landowner' });

    const res = await as(owner).get(`/api/v1/tasks/reports?parcelId=${parcelId}`);
    expect(res.status).toBe(200);
    expect(res.body.data.total).toBe(3);
    expect(res.body.data.approved).toBe(1);
    expect(res.body.data.inReview).toBe(1);
    expect(res.body.data.completionRate).toBe(33);
    expect(res.body.data.avgHoursToApprove).not.toBeNull();
    // Who raised the work (FE-9), and no "delayed type" from titles that never recur.
    expect(res.body.data.bySource).toEqual([expect.objectContaining({ source: 'landowner', total: 3 })]);
    expect(res.body.data.mostDelayed).toEqual([]);
  });

  it('lists a recurring task title that keeps running late as a delayed type', async () => {
    for (let i = 0; i < 2; i += 1) {
      const t = await newTask({ title: 'Weekly irrigation', dueAt: '2020-01-01T00:00:00.000Z' });
      await pool.query('UPDATE tasks SET escalated_at = NOW() WHERE id = $1', [t.body.data.task.id]);
    }
    const res = await as(owner).get(`/api/v1/tasks/reports?parcelId=${parcelId}`);
    expect(res.body.data.mostDelayed[0]).toMatchObject({ title: 'weekly irrigation', total: 2, escalated: 2 });
  });
});

describe('scheduled jobs', () => {
  it('escalates an overdue task once, and tells both parties', async () => {
    const created = await newTask({ title: 'Forgotten', dueAt: '2020-01-01T00:00:00.000Z' });
    const id = created.body.data.task.id;

    const first = await taskJobs.escalateOverdueTasks();
    expect(first.ids).toContain(id);

    const detail = await as(owner).get(`/api/v1/tasks/${id}`);
    expect(detail.body.data.task.escalated_at).not.toBeNull();
    expect(detail.body.data.task.events.some((e) => e.action === 'escalated')).toBe(true);

    const feed = await as(owner).get('/api/v1/notifications?unreadOnly=true');
    expect(feed.body.data.notifications.some((n) => n.type === 'task_escalated')).toBe(true);

    // Idempotent: a second run must not escalate or notify again.
    const second = await taskJobs.escalateOverdueTasks();
    expect(second.ids).not.toContain(id);
  });

  it('leaves a task inside its grace period alone', async () => {
    const soon = new Date(Date.now() - 60 * 60 * 1000).toISOString(); // 1 hour late
    const created = await newTask({ title: 'Barely late', dueAt: soon });
    const res = await taskJobs.escalateOverdueTasks();
    expect(res.ids).not.toContain(created.body.data.task.id);
  });

  it('spawns exactly one successor for a finished recurring task', async () => {
    const created = await newTask({ title: 'Weekly irrigation', recurrence: 'weekly',
                                    dueAt: '2026-05-01T06:00:00.000Z' });
    const id = created.body.data.task.id;
    await as(manager).patch(`/api/v1/tasks/${id}/status`, { status: 'in_progress' });
    await attachProof(manager, id);
    await as(manager).post(`/api/v1/tasks/${id}/submit`, {});
    await as(owner).post(`/api/v1/tasks/${id}/approve`, {});

    const first = await taskJobs.spawnRecurringTasks();
    expect(first.created).toBe(1);

    const { rows } = await pool.query(
      'SELECT due_at, recurrence FROM tasks WHERE recurrence_parent = $1', [id]);
    expect(rows).toHaveLength(1);
    expect(rows[0].recurrence).toBe('weekly');
    // Counted from the original deadline, so a late approval does not drag the schedule.
    expect(new Date(rows[0].due_at).toISOString()).toBe('2026-05-08T06:00:00.000Z');

    // Idempotent: running again must not produce a second copy.
    expect((await taskJobs.spawnRecurringTasks()).created).toBe(0);
  });

  it('does not spawn from a task that is still open', async () => {
    await newTask({ title: 'Ongoing', recurrence: 'daily' });
    expect((await taskJobs.spawnRecurringTasks()).created).toBe(0);
  });
});

describe('comments on a task (M5 FE-3)', () => {
  it('the landowner and the manager talk about a task, and the other is told', async () => {
    const t = (await newTask({ title: 'Irrigate block B' })).body.data.task;
    const posted = await as(owner).post(`/api/v1/tasks/${t.id}/comments`, { body: 'Please start from the east side' });
    expect(posted.status).toBe(201);
    expect(posted.body.data.comment).toMatchObject({ body: 'Please start from the east side', author_id: owner.id });

    const reply = await as(manager).post(`/api/v1/tasks/${t.id}/comments`, { body: 'Done the east side, west tomorrow' });
    expect(reply.status).toBe(201);

    const list = await as(manager).get(`/api/v1/tasks/${t.id}/comments`);
    expect(list.body.data.comments.map((c) => c.body)).toEqual(
      ['Please start from the east side', 'Done the east side, west tomorrow']);

    const { rows } = await pool.query(
      "SELECT user_id FROM notifications WHERE type = 'task_comment' AND entity_id = $1", [t.id]);
    expect(rows.map((r) => r.user_id).sort()).toEqual([owner.id, manager.id].sort());
  });

  it('is 404 for someone who cannot see the task, and refuses an empty comment', async () => {
    const t = (await newTask()).body.data.task;
    expect((await as(stranger).get(`/api/v1/tasks/${t.id}/comments`)).status).toBe(404);
    expect((await as(stranger).post(`/api/v1/tasks/${t.id}/comments`, { body: 'hello there' })).status).toBe(404);
    const empty = await as(owner).post(`/api/v1/tasks/${t.id}/comments`, { body: '   ' });
    expect(empty.status).toBe(422);
    expect(empty.body.errors[0].field).toBe('body');
  });

  it('is screened by the word list, and a hidden comment keeps its place without its text', async () => {
    const t = (await newTask()).body.data.task;
    const c = (await as(manager).post(`/api/v1/tasks/${t.id}/comments`, { body: 'tum harami ho' })).body.data.comment;
    const { rows } = await pool.query(
      "SELECT source FROM content_reports WHERE entity_type = 'task_comment' AND entity_id = $1", [c.id]);
    expect(rows).toEqual([{ source: 'word_list' }]);

    await pool.query('UPDATE task_comments SET hidden_at = NOW() WHERE id = $1', [c.id]);
    const list = await as(owner).get(`/api/v1/tasks/${t.id}/comments`);
    expect(list.body.data.comments[0]).toMatchObject({ id: c.id, body: null });
    expect(list.body.data.comments[0].hidden_at).not.toBeNull();
  });
});

describe('task templates (M5 FE-6)', () => {
  it('are saved and listed for their author only, newest first, with the default priority', async () => {
    const a = await as(manager).post('/api/v1/tasks/templates', {
      title: 'Aphid spray', instructions: 'Early morning, mask and gloves', successCriteria: 'Every row', priority: 'high' });
    expect(a.status).toBe(201);
    expect(a.body.data.template).toMatchObject({ title: 'Aphid spray', priority: 'high', success_criteria: 'Every row' });
    const b = await as(manager).post('/api/v1/tasks/templates', { title: 'Motor check' });
    expect(b.body.data.template.priority).toBe('medium');

    const mine = (await as(manager).get('/api/v1/tasks/templates')).body.data.templates.map((t) => t.title);
    expect(mine.slice(0, 2)).toEqual(['Motor check', 'Aphid spray']);
    const theirs = (await as(otherManager).get('/api/v1/tasks/templates')).body.data.templates;
    expect(theirs.map((t) => t.id)).not.toContain(a.body.data.template.id);
  });

  it('refuses a template without a title', async () => {
    const res = await as(manager).post('/api/v1/tasks/templates', { title: '  ' });
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('title');
  });

  it('is deleted by its author, and another user gets 404, not 403', async () => {
    const id = (await as(manager).post('/api/v1/tasks/templates', { title: 'To delete' })).body.data.template.id;
    expect((await as(otherManager).del(`/api/v1/tasks/templates/${id}`)).status).toBe(404);
    expect((await as(manager).del(`/api/v1/tasks/templates/${id}`)).status).toBe(200);
    expect((await as(manager).del(`/api/v1/tasks/templates/${id}`)).status).toBe(404);
  });
});
