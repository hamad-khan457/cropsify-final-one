/**
 * Notifications: the feed API, and the delivery rules that decide which channels
 * carry a notification. The rules are the part worth testing — an off-by-one in
 * the quiet-hours window silently mutes a farmer's weather alert.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const service = require('../src/modules/notifications/notification.service');

let owner;   // { id, token }
let other;   // a second user, to prove rows are not shared

async function makeUser(role = 'landowner') {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ('Notify Test', $1, 'x', $2, TRUE)
     RETURNING id, role, email`,
    [`notify-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

beforeAll(async () => {
  await pool.query('SELECT 1');
  owner = await makeUser('landowner');
  other = await makeUser('manager');
});

afterAll(async () => {
  for (const u of [owner, other]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

beforeEach(async () => {
  await pool.query('DELETE FROM notifications WHERE user_id = ANY($1)', [[owner.id, other.id]]);
  await pool.query('DELETE FROM notification_preferences WHERE user_id = ANY($1)', [[owner.id, other.id]]);
});

const get = (path, u = owner) =>
  request(app).get(path).set('Authorization', `Bearer ${u.token}`);

describe('notify() — the single entry point', () => {
  it('records the notification and reports the channels it should go out on', async () => {
    const result = await service.notify(owner.id, 'task_assigned', {
      title: 'Apply urea — Plot A',
      body: 'Due Thursday',
      entityType: 'task',
      entityId: '11111111-1111-1111-1111-111111111111',
    });

    expect(result.notification.title).toBe('Apply urea — Plot A');
    expect(result.notification.is_read).toBe(false);
    expect(result.notification.entity_type).toBe('task');
    // No preferences row exists, so the table's own defaults apply.
    expect(result.channels).toMatchObject({ inApp: true, push: true, email: true, sms: false });
  });

  it('refuses an unknown type instead of writing a row nobody will read', async () => {
    await expect(service.notify(owner.id, 'not_a_real_type', { title: 'x' }))
      .rejects.toThrow(/Unknown notification type/);

    const { rows } = await pool.query(
      'SELECT COUNT(*)::int AS c FROM notifications WHERE user_id = $1', [owner.id],
    );
    expect(rows[0].c).toBe(0);
  });

  it('never throws into the caller — a failed notification must not undo the action', async () => {
    // A user id that does not exist violates the foreign key.
    const result = await service.notify(
      '00000000-0000-0000-0000-000000000000', 'task_assigned', { title: 'orphan' },
    );
    expect(result).toBeNull();
  });
});

describe('delivery rules', () => {
  it('honours the channel toggles', () => {
    const channels = service.resolveChannels(
      'task_assigned',
      { push_alerts: false, email_digest: true, sms_alerts: true },
    );
    expect(channels).toMatchObject({ inApp: true, push: false, email: true, sms: true });
  });

  it('holds routine alerts during quiet hours but still records them', () => {
    const prefs = { push_alerts: true, email_digest: true, sms_alerts: true,
                    quiet_hours_start: '22:00:00', quiet_hours_end: '06:00:00' };
    const atMidnightPkt = new Date(Date.UTC(2026, 0, 1, 19, 0)); // 00:00 PKT

    const channels = service.resolveChannels('task_assigned', prefs, atMidnightPkt);
    expect(channels.push).toBe(false);
    expect(channels.email).toBe(false);
    // The row is still written — the feed is the record, not the delivery.
    expect(channels.inApp).toBe(true);
  });

  it('lets urgent alerts through quiet hours', () => {
    const prefs = { push_alerts: true, email_digest: true, sms_alerts: false,
                    quiet_hours_start: '22:00:00', quiet_hours_end: '06:00:00' };
    const atMidnightPkt = new Date(Date.UTC(2026, 0, 1, 19, 0));

    // A storm 12 hours out loses its value if it waits until morning.
    expect(service.resolveChannels('weather_alert', prefs, atMidnightPkt).push).toBe(true);
    expect(service.resolveChannels('budget_threshold', prefs, atMidnightPkt).push).toBe(true);
  });

  it('handles a quiet window that wraps past midnight', () => {
    const prefs = { quiet_hours_start: '22:00:00', quiet_hours_end: '06:00:00', push_alerts: true };
    const at = (pktHour) => new Date(Date.UTC(2026, 0, 1, (pktHour - 5 + 24) % 24, 0));

    expect(service.inQuietHours(prefs, at(23))).toBe(true);   // inside, before midnight
    expect(service.inQuietHours(prefs, at(2))).toBe(true);    // inside, after midnight
    expect(service.inQuietHours(prefs, at(21))).toBe(false);  // just before it opens
    expect(service.inQuietHours(prefs, at(6))).toBe(false);   // end is exclusive
    expect(service.inQuietHours(prefs, at(12))).toBe(false);  // the middle of the day
  });

  it('treats a same-day window normally, and an unset one as no quiet hours', () => {
    const daytime = { quiet_hours_start: '13:00:00', quiet_hours_end: '15:00:00' };
    const at = (pktHour) => new Date(Date.UTC(2026, 0, 1, (pktHour - 5 + 24) % 24, 0));
    expect(service.inQuietHours(daytime, at(14))).toBe(true);
    expect(service.inQuietHours(daytime, at(16))).toBe(false);

    expect(service.inQuietHours({}, at(3))).toBe(false);
    expect(service.inQuietHours({ quiet_hours_start: '22:00:00', quiet_hours_end: '22:00:00' }, at(22)))
      .toBe(false);
  });
});

describe('GET /api/v1/notifications', () => {
  it('returns the feed newest first with an unread count', async () => {
    await service.notify(owner.id, 'task_assigned', { title: 'first' });
    await service.notify(owner.id, 'expense_submitted', { title: 'second' });

    const res = await get('/api/v1/notifications');
    expect(res.status).toBe(200);
    expect(res.body.data.notifications.map((n) => n.title)).toEqual(['second', 'first']);
    expect(res.body.data.unreadCount).toBe(2);
  });

  it('never leaks another user’s notifications', async () => {
    await service.notify(other.id, 'task_assigned', { title: 'not yours' });

    const res = await get('/api/v1/notifications');
    expect(res.status).toBe(200);
    expect(res.body.data.notifications).toHaveLength(0);
    expect(res.body.data.unreadCount).toBe(0);
  });

  it('filters to unread and paginates', async () => {
    for (const title of ['a', 'b', 'c']) {
      await service.notify(owner.id, 'task_assigned', { title });
    }
    const all = await get('/api/v1/notifications');
    await request(app)
      .patch(`/api/v1/notifications/${all.body.data.notifications[0].id}/read`)
      .set('Authorization', `Bearer ${owner.token}`);

    const unread = await get('/api/v1/notifications?unreadOnly=true');
    expect(unread.body.data.notifications).toHaveLength(2);
    // unreadCount is the true total, not the size of this page.
    expect(unread.body.data.unreadCount).toBe(2);

    const page = await get('/api/v1/notifications?limit=1&offset=1');
    expect(page.body.data.notifications).toHaveLength(1);
    expect(page.body.data.notifications[0].title).toBe('b');
  });

  it('rejects a nonsense limit with a field error', async () => {
    const res = await get('/api/v1/notifications?limit=500');
    expect(res.status).toBe(422);
    expect(res.body.errors.find((e) => e.field === 'limit')).toBeDefined();
  });

  it('requires a token', async () => {
    expect((await request(app).get('/api/v1/notifications')).status).toBe(401);
  });
});

describe('marking read', () => {
  it('marks one and stamps read_at', async () => {
    const { notification } = await service.notify(owner.id, 'task_assigned', { title: 'x' });

    const res = await request(app)
      .patch(`/api/v1/notifications/${notification.id}/read`)
      .set('Authorization', `Bearer ${owner.token}`);

    expect(res.status).toBe(200);
    expect(res.body.data.notification.is_read).toBe(true);
    expect(res.body.data.notification.read_at).not.toBeNull();
    expect(await service.unreadCount(owner.id)).toBe(0);
  });

  it('returns 404, not 403, for someone else’s notification', async () => {
    const { notification } = await service.notify(other.id, 'task_assigned', { title: 'theirs' });

    const res = await request(app)
      .patch(`/api/v1/notifications/${notification.id}/read`)
      .set('Authorization', `Bearer ${owner.token}`);

    // 403 would confirm the id exists.
    expect(res.status).toBe(404);

    const { rows } = await pool.query('SELECT is_read FROM notifications WHERE id = $1', [notification.id]);
    expect(rows[0].is_read).toBe(false);
  });

  it('rejects a malformed id with 422 rather than a database error', async () => {
    const res = await request(app)
      .patch('/api/v1/notifications/not-a-uuid/read')
      .set('Authorization', `Bearer ${owner.token}`);
    expect(res.status).toBe(422);
  });

  it('marks all read and is a no-op the second time', async () => {
    await service.notify(owner.id, 'task_assigned', { title: 'a' });
    await service.notify(owner.id, 'task_assigned', { title: 'b' });

    const first = await request(app).post('/api/v1/notifications/read-all')
      .set('Authorization', `Bearer ${owner.token}`);
    expect(first.body.data.updated).toBe(2);

    const second = await request(app).post('/api/v1/notifications/read-all')
      .set('Authorization', `Bearer ${owner.token}`);
    expect(second.body.data.updated).toBe(0);
  });

  it('read-all does not touch another user’s rows', async () => {
    await service.notify(other.id, 'task_assigned', { title: 'theirs' });
    await service.notify(owner.id, 'task_assigned', { title: 'mine' });

    await request(app).post('/api/v1/notifications/read-all')
      .set('Authorization', `Bearer ${owner.token}`);

    expect(await service.unreadCount(other.id)).toBe(1);
  });
});

describe('PUT /api/v1/users/me/notifications', () => {
  const put = (body, u = owner) =>
    request(app).put('/api/v1/users/me/notifications')
      .set('Authorization', `Bearer ${u.token}`).send(body);

  it('changes only what was sent, keeping the rest', async () => {
    expect((await put({ smsAlerts: true, quietHoursStart: '22:00', quietHoursEnd: '06:00' })).status)
      .toBe(200);

    // A settings screen flipping one switch sends one field. It must not reset
    // — or null out — the others.
    const res = await put({ pushAlerts: false });
    expect(res.status).toBe(200);

    const row = (await get('/api/v1/users/me/notifications')).body.data.preferences;
    expect(row.push_alerts).toBe(false);
    expect(row.sms_alerts).toBe(true);
    expect(row.email_digest).toBe(true);
    expect(row.quiet_hours_start).toMatch(/^22:00/);
  });

  it('clears quiet hours when asked to explicitly', async () => {
    await put({ quietHoursStart: '22:00', quietHoursEnd: '06:00' });
    await put({ quietHoursStart: null, quietHoursEnd: null });
    const row = (await get('/api/v1/users/me/notifications')).body.data.preferences;
    expect(row.quiet_hours_start).toBeNull();
  });
});
