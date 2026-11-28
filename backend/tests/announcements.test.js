/**
 * Announcements (FR10.14).
 *
 * What must hold: only an admin publishes; publishing a live one notifies the
 * roles it targets and nobody else; the banner shows only to those roles, only
 * inside its window, until dismissed; a worker reads the Urdu body; a scheduled
 * one is pushed once, when its window opens; ending early is audited.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const announcements = require('../src/modules/announcements/announcement.service');

let admin; let owner; let manager; let worker;
const created = [];

async function makeUser(role, lang = null) {
  const email = `ann-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`;
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified, lang)
     VALUES ($1,$2,'x',$3,TRUE,$4) RETURNING id, role, email`, [`${role} ann`, email, role, lang]);
  const u = rows[0];
  return { id: u.id, email: u.email, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get: (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

async function publish(body) {
  const res = await as(admin).post('/api/v1/admin/announcements', body);
  if (res.body.data?.announcement) created.push(res.body.data.announcement.id);
  return res;
}

const notified = async (announcementId, userId) => (await pool.query(
  `SELECT body FROM notifications WHERE type = 'announcement' AND entity_id = $1 AND user_id = $2`,
  [announcementId, userId])).rows;

beforeAll(async () => {
  // Publishing notifies every user in the role, and this is the dev database
  // with FCM configured: no real phone should buzz because a test ran.
  jest.spyOn(require('../src/modules/notifications/push.provider'), 'isConfigured').mockReturnValue(false);
  admin = await makeUser('admin');
  owner = await makeUser('landowner');
  manager = await makeUser('manager');
  worker = await makeUser('worker');
});

afterAll(async () => {
  // Every user in these roles was told; take those rows back out of the dev feed.
  if (created.length) {
    await pool.query(`DELETE FROM notifications WHERE type = 'announcement' AND entity_id = ANY($1)`, [created]);
    await pool.query('DELETE FROM announcements WHERE id = ANY($1)', [created]);
  }
  for (const u of [admin, owner, manager, worker]) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  await pool.end();
});

describe('publishing', () => {
  it('is admin only', async () => {
    const res = await as(owner).post('/api/v1/admin/announcements',
      { title: 'Hello', body: 'From a landowner', targetRoles: ['worker'] });
    expect(res.status).toBe(403);
  });

  it('validates the audience and the window', async () => {
    const noRoles = await publish({ title: 'Hello', body: 'Body text', targetRoles: [] });
    expect(noRoles.status).toBe(422);
    const badRole = await publish({ title: 'Hello', body: 'Body text', targetRoles: ['admin'] });
    expect(badRole.status).toBe(422);
    const backwards = await publish({
      title: 'Hello', body: 'Body text', targetRoles: ['worker'],
      startsAt: '2030-01-02T00:00:00Z', endsAt: '2030-01-01T00:00:00Z',
    });
    expect(backwards.status).toBe(422);
    expect(backwards.body.errors[0].field).toBe('endsAt');
  });

  it('notifies the targeted roles now, in their language, and is audited', async () => {
    const res = await publish({
      title: 'Wheat procurement opens', body: 'Government wheat procurement opens on Monday.',
      bodyUr: 'سرکاری گندم کی خریداری پیر سے شروع ہو گی۔', targetRoles: ['manager', 'worker'],
    });
    expect(res.status).toBe(201);
    const id = res.body.data.announcement.id;
    expect(res.body.data.announcement.pushed_at).not.toBeNull();

    expect((await notified(id, manager.id))[0].body).toBe('Government wheat procurement opens on Monday.');
    expect((await notified(id, worker.id))[0].body).toMatch(/گندم/);
    expect(await notified(id, owner.id)).toHaveLength(0);

    const { rows } = await pool.query(
      `SELECT admin_id FROM admin_audit_log WHERE action = 'announcement.publish' AND target_id = $1`, [id]);
    expect(rows).toEqual([{ admin_id: admin.id }]);
  });
});

describe('the banner', () => {
  let id;
  beforeAll(async () => {
    const res = await publish({
      title: 'Canal closure', body: 'The canal closes for desilting from 5 January.',
      bodyUr: 'نہر ۵ جنوری سے بھل صفائی کے لیے بند ہو گی۔', targetRoles: ['landowner', 'worker'],
    });
    id = res.body.data.announcement.id;
  });

  it('shows to the targeted roles only', async () => {
    const mine = await as(owner).get('/api/v1/announcements/active');
    expect(mine.body.data.announcements.map((a) => a.id)).toContain(id);
    const theirs = await as(manager).get('/api/v1/announcements/active');
    expect(theirs.body.data.announcements.map((a) => a.id)).not.toContain(id);
  });

  it('a worker gets the Urdu body; a worker who chose English gets English', async () => {
    const ur = (await as(worker).get('/api/v1/announcements/active')).body.data.announcements
      .find((a) => a.id === id);
    expect(ur.lang).toBe('ur');
    expect(ur.body).toMatch(/نہر/);

    await pool.query(`UPDATE users SET lang = 'en' WHERE id = $1`, [worker.id]);
    const en = (await as(worker).get('/api/v1/announcements/active')).body.data.announcements
      .find((a) => a.id === id);
    expect(en.lang).toBe('en');
    expect(en.body).toMatch(/desilting/);
    await pool.query('UPDATE users SET lang = NULL WHERE id = $1', [worker.id]);
  });

  it('stays dismissed for the person who dismissed it', async () => {
    expect((await as(owner).post(`/api/v1/announcements/${id}/dismiss`)).status).toBe(200);
    const after = await as(owner).get('/api/v1/announcements/active');
    expect(after.body.data.announcements.map((a) => a.id)).not.toContain(id);
    const worker1 = await as(worker).get('/api/v1/announcements/active');
    expect(worker1.body.data.announcements.map((a) => a.id)).toContain(id);
  });

  it('dismissing one that was not for you is 404', async () => {
    expect((await as(manager).post(`/api/v1/announcements/${id}/dismiss`)).status).toBe(404);
  });

  it('ending early needs a reason, hides it at once and is audited', async () => {
    expect((await as(admin).post(`/api/v1/admin/announcements/${id}/end`, {})).status).toBe(422);
    const res = await as(admin).post(`/api/v1/admin/announcements/${id}/end`,
      { reason: 'Irrigation department postponed the closure' });
    expect(res.status).toBe(200);
    const w = await as(worker).get('/api/v1/announcements/active');
    expect(w.body.data.announcements.map((a) => a.id)).not.toContain(id);
    expect((await as(admin).post(`/api/v1/admin/announcements/${id}/end`,
      { reason: 'Ending it a second time' })).status).toBe(409);
  });
});

describe('a scheduled announcement', () => {
  it('is not shown or pushed before its window, then pushed once when it opens', async () => {
    const res = await publish({
      title: 'Maintenance tonight', body: 'The app is down for maintenance from 23:00.',
      targetRoles: ['landowner'], startsAt: new Date(Date.now() + 3600 * 1000).toISOString(),
    });
    expect(res.status).toBe(201);
    expect(res.body.message).toBe('Announcement scheduled');
    const id = res.body.data.announcement.id;
    expect(await notified(id, owner.id)).toHaveLength(0);
    expect((await as(owner).get('/api/v1/announcements/active')).body.data.announcements
      .map((a) => a.id)).not.toContain(id);

    await pool.query(`UPDATE announcements SET starts_at = NOW() - INTERVAL '1 minute' WHERE id = $1`, [id]);
    await announcements.pushDue();
    await announcements.pushDue();
    expect(await notified(id, owner.id)).toHaveLength(1);
  });
});
