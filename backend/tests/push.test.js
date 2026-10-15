/**
 * Push notifications: which phones get them, what they say, and that a failing
 * push never breaks the action behind it.
 *
 * Firebase is never contacted — the push provider is stubbed with jest.spyOn,
 * the same way the invitation tests stand in for SMTP.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const service = require('../src/modules/notifications/notification.service');
const pushProvider = require('../src/modules/notifications/push.provider');

let owner; let other;
const TOKEN = (n) => `test-fcm-token-${n}-${'x'.repeat(40)}`;

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ('Push Test', $1, 'x', $2, TRUE) RETURNING id, role, email`,
    [`push-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  del:  (p, b) => request(app).delete(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

const devicesOf = async (userId) => (await pool.query(
  'SELECT token, platform FROM device_tokens WHERE user_id = $1 ORDER BY token', [userId])).rows;

beforeAll(async () => {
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
  jest.restoreAllMocks();
  await pool.query('DELETE FROM device_tokens WHERE user_id = ANY($1)', [[owner.id, other.id]]);
  await pool.query('DELETE FROM notifications WHERE user_id = ANY($1)', [[owner.id, other.id]]);
  await pool.query('DELETE FROM notification_preferences WHERE user_id = ANY($1)', [[owner.id, other.id]]);
});

/** Push "configured", with send() recorded instead of going to Google. */
function stubPush(result = (tokens) => ({ sent: tokens.length, deadTokens: [] })) {
  jest.spyOn(pushProvider, 'isConfigured').mockReturnValue(true);
  return jest.spyOn(pushProvider, 'send').mockImplementation(async (tokens) => result(tokens));
}

describe('registering a phone', () => {
  it('stores the token for the signed-in user', async () => {
    const res = await as(owner).post('/api/v1/notifications/devices',
      { token: TOKEN(1), platform: 'android' });
    expect(res.status).toBe(201);
    expect(await devicesOf(owner.id)).toEqual([{ token: TOKEN(1), platform: 'android' }]);
  });

  it('moves a phone to whoever signs in on it next', async () => {
    await as(owner).post('/api/v1/notifications/devices', { token: TOKEN(2), platform: 'android' });
    await as(other).post('/api/v1/notifications/devices', { token: TOKEN(2), platform: 'android' });
    expect(await devicesOf(owner.id)).toEqual([]);
    expect(await devicesOf(other.id)).toHaveLength(1);
  });

  it('unregisters on sign-out, and cannot unregister someone else’s phone', async () => {
    await as(owner).post('/api/v1/notifications/devices', { token: TOKEN(3), platform: 'ios' });

    await as(other).del('/api/v1/notifications/devices', { token: TOKEN(3) });
    expect(await devicesOf(owner.id)).toHaveLength(1);

    const res = await as(owner).del('/api/v1/notifications/devices', { token: TOKEN(3) });
    expect(res.status).toBe(200);
    expect(await devicesOf(owner.id)).toEqual([]);
  });

  it('refuses a missing token or an unknown platform, on the field', async () => {
    const res = await as(owner).post('/api/v1/notifications/devices', { platform: 'windows' });
    expect(res.status).toBe(422);
    const fields = res.body.errors.map((e) => e.field);
    expect(fields).toEqual(expect.arrayContaining(['token', 'platform']));
  });

  it('needs a signed-in user', async () => {
    const res = await request(app).post('/api/v1/notifications/devices')
      .send({ token: TOKEN(4), platform: 'android' });
    expect(res.status).toBe(401);
  });
});

describe('notify() sends a push', () => {
  beforeEach(async () => {
    await as(owner).post('/api/v1/notifications/devices', { token: TOKEN(10), platform: 'android' });
    await as(owner).post('/api/v1/notifications/devices', { token: TOKEN(11), platform: 'ios' });
  });

  it('to every phone of the user, with what the app needs to open the right screen', async () => {
    const send = stubPush();
    const { notification } = await service.notify(owner.id, 'task_assigned', {
      title: 'Apply urea — Plot A', body: 'Due Thursday',
      entityType: 'task', entityId: '11111111-1111-1111-1111-111111111111',
    });
    await service.pendingPush();

    expect(send).toHaveBeenCalledTimes(1);
    const [tokens, message] = send.mock.calls[0];
    expect(tokens.sort()).toEqual([TOKEN(10), TOKEN(11)].sort());
    expect(message.notification).toEqual({ title: 'Apply urea — Plot A', body: 'Due Thursday' });
    expect(message.data).toEqual({
      notificationId: notification.id, type: 'task_assigned',
      entityType: 'task', entityId: '11111111-1111-1111-1111-111111111111',
    });
    // Routine: the quieter channel.
    expect(message.android.notification.channelId).toBe('general');
    // The iOS badge matches the unread count.
    expect(message.apns.payload.aps.badge).toBe(1);

    const { rows } = await pool.query(
      'SELECT delivered_push FROM notifications WHERE id = $1', [notification.id]);
    expect(rows[0].delivered_push).toBe(true);
  });

  it('urgent types go on the loud channel, at high priority', () => {
    const msg = service.buildMessage('weather_alert', { id: 'n1', title: 'Storm', body: null }, 3);
    expect(msg.android.priority).toBe('high');
    expect(msg.android.notification.channelId).toBe('urgent');
    expect(msg.apns.headers['apns-priority']).toBe('10');
    // FCM data values must all be strings.
    Object.values(msg.data).forEach((v) => expect(typeof v).toBe('string'));
  });

  it('not when the user turned push off — the in-app row is still written', async () => {
    const send = stubPush();
    await pool.query(
      `INSERT INTO notification_preferences (user_id, push_alerts, email_digest, sms_alerts)
       VALUES ($1, FALSE, TRUE, FALSE)`, [owner.id]);

    const result = await service.notify(owner.id, 'task_assigned', { title: 'Quiet one' });
    await service.pendingPush();
    expect(result.notification).toBeTruthy();
    expect(send).not.toHaveBeenCalled();
  });

  it('quiet hours hold a routine push but not an urgent one', async () => {
    const send = stubPush();
    // A window covering (almost) the whole day, so the test does not depend on the clock.
    await pool.query(
      `INSERT INTO notification_preferences
         (user_id, push_alerts, email_digest, sms_alerts, quiet_hours_start, quiet_hours_end)
       VALUES ($1, TRUE, TRUE, FALSE, '00:00', '23:59')`, [owner.id]);

    await service.notify(owner.id, 'task_assigned', { title: 'Can wait' });
    await service.pendingPush();
    expect(send).not.toHaveBeenCalled();

    await service.notify(owner.id, 'weather_alert', { title: 'Storm tonight' });
    await service.pendingPush();
    expect(send).toHaveBeenCalledTimes(1);
  });

  it('forgets phones Firebase says are gone', async () => {
    stubPush((tokens) => ({ sent: tokens.length - 1, deadTokens: [TOKEN(10)] }));
    await service.notify(owner.id, 'task_assigned', { title: 'Hello' });
    await service.pendingPush();
    expect((await devicesOf(owner.id)).map((d) => d.token)).toEqual([TOKEN(11)]);
  });

  it('a failing push never breaks the action that caused it', async () => {
    jest.spyOn(pushProvider, 'isConfigured').mockReturnValue(true);
    jest.spyOn(pushProvider, 'send').mockRejectedValue(new Error('FCM is down'));
    const result = await service.notify(owner.id, 'expense_approved', { title: 'Approved' });
    await service.pendingPush();
    expect(result.notification.title).toBe('Approved');
  });

  it('sends nothing when push is not configured', async () => {
    jest.spyOn(pushProvider, 'isConfigured').mockReturnValue(false);
    const send = jest.spyOn(pushProvider, 'send');
    await service.notify(owner.id, 'task_assigned', { title: 'In-app only' });
    await service.pendingPush();
    expect(send).not.toHaveBeenCalled();
  });

  it('sends nothing to a user with no phone registered', async () => {
    const send = stubPush();
    await service.notify(other.id, 'task_assigned', { title: 'No phone' });
    await service.pendingPush();
    expect(send).not.toHaveBeenCalled();
  });
});

describe('the push provider', () => {
  it('is off — not broken — without credentials', () => {
    const saved = [process.env.FIREBASE_SERVICE_ACCOUNT, process.env.FIREBASE_SERVICE_ACCOUNT_FILE];
    delete process.env.FIREBASE_SERVICE_ACCOUNT;
    delete process.env.FIREBASE_SERVICE_ACCOUNT_FILE;
    pushProvider.reset();
    expect(pushProvider.isConfigured()).toBe(false);
    [process.env.FIREBASE_SERVICE_ACCOUNT, process.env.FIREBASE_SERVICE_ACCOUNT_FILE] = saved;
    pushProvider.reset();
  });

  it('knows a dead phone from a bad message', () => {
    // What FCM actually answers (checked against the live service).
    expect(pushProvider.isDeadToken({ code: 'messaging/registration-token-not-registered',
      message: 'NotRegistered' })).toBe(true);
    expect(pushProvider.isDeadToken({ code: 'messaging/invalid-argument',
      message: 'The registration token is not a valid FCM registration token' })).toBe(true);
    // invalid-argument about our own payload must not delete a working phone.
    expect(pushProvider.isDeadToken({ code: 'messaging/invalid-argument',
      message: 'Invalid JSON payload received' })).toBe(false);
    expect(pushProvider.isDeadToken({ code: 'messaging/internal-error', message: 'x' })).toBe(false);
  });

  it('a malformed key turns push off instead of crashing the API', () => {
    const saved = process.env.FIREBASE_SERVICE_ACCOUNT;
    process.env.FIREBASE_SERVICE_ACCOUNT = '{not json';
    pushProvider.reset();
    const spy = jest.spyOn(console, 'error').mockImplementation(() => {});
    expect(pushProvider.isConfigured()).toBe(false);
    spy.mockRestore();
    if (saved === undefined) delete process.env.FIREBASE_SERVICE_ACCOUNT;
    else process.env.FIREBASE_SERVICE_ACCOUNT = saved;
    pushProvider.reset();
  });
});
