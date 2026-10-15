/**
 * Help & support: the help centre per role, requests and their conversation,
 * and the Cropsify team's side in the admin panel.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const mailer = require('../src/utils/email.utils');

const sendReply = jest.spyOn(mailer, 'sendSupportReplyEmail').mockResolvedValue();

const users = [];
let landowner; let manager; let worker; let admin; let other;

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1, $2, 'x', $3, TRUE) RETURNING id, role, email`,
    [`Support ${role}`, `sup-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  users.push(u.id);
  return { ...u, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get: (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  put: (p, b) => request(app).put(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

const newTicket = (u, over = {}) => as(u).post('/api/v1/support/tickets', {
  topic: 'app_problem',
  subject: 'Map will not load',
  message: 'The health map stays blank on my phone.',
  diagnostics: { device: 'Samsung A51', os: 'Android 13', appVersion: '1.0.0+1', online: true, evil: { x: 1 } },
  ...over,
});

beforeAll(async () => {
  landowner = await makeUser('landowner');
  manager = await makeUser('manager');
  worker = await makeUser('worker');
  admin = await makeUser('admin');
  other = await makeUser('landowner');
});

afterAll(async () => {
  await pool.query("DELETE FROM support_faqs WHERE slug LIKE 'test-%'");
  await pool.query('DELETE FROM users WHERE id = ANY($1)', [users]);
  await pool.end();
});

describe('help centre', () => {
  test('each role sees only its own FAQs, plus contact details', async () => {
    const lo = await as(landowner).get('/api/v1/support');
    expect(lo.status).toBe(200);
    expect(lo.body.data.contact.email).toBeTruthy();
    expect(lo.body.data.contact.phone).toBeTruthy();
    const loSlugs = lo.body.data.faqs.map((f) => f.slug);
    expect(loSlugs).toContain('start-landowner-parcel');
    expect(loSlugs).not.toContain('start-worker-checkin');

    const wk = await as(worker).get('/api/v1/support');
    const wkFaqs = wk.body.data.faqs;
    expect(wkFaqs.map((f) => f.slug)).toContain('start-worker-checkin');
    expect(wkFaqs.map((f) => f.slug)).not.toContain('billing-pro');
    // The worker app runs in Urdu.
    expect(wkFaqs.find((f) => f.slug === 'start-worker-checkin').answer_ur).toBeTruthy();
  });

  test('an unpublished FAQ is hidden from users, and admins can edit it back', async () => {
    const created = await as(admin).post('/api/v1/admin/support/faqs', {
      slug: 'test-hidden', category: 'app', roles: ['manager'],
      question: 'Test question?', answer: 'Test answer.', isPublished: false,
    });
    expect(created.status).toBe(201);
    let m = await as(manager).get('/api/v1/support');
    expect(m.body.data.faqs.map((f) => f.slug)).not.toContain('test-hidden');

    const updated = await as(admin).put(`/api/v1/admin/support/faqs/${created.body.data.id}`, { isPublished: true });
    expect(updated.status).toBe(200);
    expect(updated.body.data.question).toBe('Test question?');
    m = await as(manager).get('/api/v1/support');
    expect(m.body.data.faqs.map((f) => f.slug)).toContain('test-hidden');
  });

  test('admins have no help centre of their own, and users cannot edit FAQs', async () => {
    expect((await as(admin).get('/api/v1/support')).status).toBe(403);
    expect((await as(landowner).get('/api/v1/admin/support/faqs')).status).toBe(403);
    expect((await as(manager).get('/api/v1/admin/support/tickets')).status).toBe(403);
  });
});

describe('requests', () => {
  test('the server sets priority, status and diagnostics — not the phone', async () => {
    const res = await newTicket(landowner, { priority: 'low', status: 'resolved' });
    expect(res.status).toBe(201);
    const t = res.body.data;
    expect(t.priority).toBe('medium');            // app_problem
    expect(t.status).toBe('open');
    expect(t.ref).toBeTruthy();
    expect(t.diagnostics).toEqual({
      device: 'Samsung A51', os: 'Android 13', appVersion: '1.0.0+1', online: true, role: 'landowner',
    });
    expect(t.messages).toHaveLength(1);
    expect(t.messages[0].from_staff).toBe(false);
  });

  test('what the request says can raise its priority', async () => {
    const res = await newTicket(manager, {
      topic: 'other', subject: 'Money gone', message: 'I paid but Pro never switched on for me.',
    });
    expect(res.body.data.priority).toBe('urgent');
  });

  test('a bad topic or empty message is rejected field by field', async () => {
    const res = await newTicket(worker, { topic: 'nonsense', message: 'short' });
    expect(res.status).toBe(422);
    const fields = res.body.errors.map((e) => e.field);
    expect(fields).toEqual(expect.arrayContaining(['topic', 'message']));
  });

  test("nobody can read or answer someone else's request", async () => {
    const mine = (await newTicket(other)).body.data;
    expect((await as(landowner).get(`/api/v1/support/tickets/${mine.id}`)).status).toBe(404);
    expect((await as(landowner).post(`/api/v1/support/tickets/${mine.id}/messages`, { body: 'hi' })).status).toBe(404);
    const list = await as(landowner).get('/api/v1/support/tickets');
    expect(list.body.data.tickets.map((t) => t.id)).not.toContain(mine.id);
  });

  test('a photo must be the sender’s own support upload', async () => {
    const { rows } = await pool.query(
      `INSERT INTO attachments (uploaded_by, kind, mime_type, size_bytes, storage_path)
       VALUES ($1, 'support_photo', 'image/png', 10, $2) RETURNING id`,
      [other.id, `support/test-${Date.now()}.png`],
    );
    const res = await newTicket(worker, { attachmentId: rows[0].id });
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('attachmentId');
  });

  test('no more than five requests waiting at once', async () => {
    const u = await makeUser('worker');
    for (let i = 0; i < 5; i += 1) expect((await newTicket(u)).status).toBe(201);
    const sixth = await newTicket(u);
    expect(sixth.status).toBe(429);
    expect(sixth.body.code).toBe('TOO_MANY_REQUESTS');
    const home = await as(u).get('/api/v1/support');
    expect(home.body.data.activeTickets).toBe(5);
  });
});

describe('the conversation', () => {
  let ticket;

  beforeAll(async () => {
    ticket = (await newTicket(landowner, { subject: 'Cannot add parcel' })).body.data;
  });

  test('the queue shows it to the team, with who asked', async () => {
    const q = await as(admin).get('/api/v1/admin/support/tickets?q=Cannot%20add%20parcel');
    expect(q.status).toBe(200);
    const row = q.body.data.tickets.find((t) => t.id === ticket.id);
    expect(row.user_role).toBe('landowner');
    expect(q.body.data.summary.open).toBeGreaterThan(0);

    const byRef = await as(admin).get(`/api/v1/admin/support/tickets?q=%23${ticket.ref}`);
    expect(byRef.body.data.tickets.map((t) => t.id)).toContain(ticket.id);
  });

  test('a reply from the team notifies the user and emails a copy', async () => {
    sendReply.mockClear();
    const res = await as(admin).post(`/api/v1/admin/support/tickets/${ticket.id}/messages`, {
      body: 'Please draw at least three corners on the map.',
    });
    expect(res.status).toBe(201);
    expect(res.body.data.status).toBe('answered');

    const { rows } = await pool.query(
      `SELECT type, entity_id FROM notifications WHERE user_id = $1 AND type = 'support_reply'`,
      [landowner.id],
    );
    expect(rows.map((r) => r.entity_id)).toContain(ticket.id);
    expect(sendReply).toHaveBeenCalledWith(landowner.email, expect.objectContaining({ ref: ticket.ref }));

    const mine = await as(landowner).get(`/api/v1/support/tickets/${ticket.id}`);
    expect(mine.body.data.messages.map((m) => m.from_staff)).toEqual([false, true]);
    expect(mine.body.data.messages[1].author_name).toBe('Cropsify support');
  });

  test('rating waits for the request to be resolved', async () => {
    const early = await as(landowner).post(`/api/v1/support/tickets/${ticket.id}/rating`, { rating: 5 });
    expect(early.status).toBe(409);

    const resolved = await as(admin).post(`/api/v1/admin/support/tickets/${ticket.id}/resolve`, {});
    expect(resolved.status).toBe(200);
    expect(resolved.body.data.status).toBe('resolved');
    expect(resolved.body.data.resolved_at).toBeTruthy();

    const rated = await as(landowner).post(`/api/v1/support/tickets/${ticket.id}/rating`, { rating: 4, note: 'Quick' });
    expect(rated.status).toBe(200);
    expect(rated.body.data.rating).toBe(4);
  });

  test('writing again reopens a resolved request and clears the old rating', async () => {
    const res = await as(landowner).post(`/api/v1/support/tickets/${ticket.id}/messages`, {
      body: 'It happened again today.',
    });
    expect(res.status).toBe(201);
    expect(res.body.data.status).toBe('open');
    expect(res.body.data.resolved_at).toBeNull();
    expect(res.body.data.rating).toBeNull();
  });
});
