/**
 * The four switches in the app's Notifications settings, end to end:
 *   Push         — covered in push.test.js
 *   Quiet hours  — covered in notifications.test.js / push.test.js
 *   Email        — the 7 PM daily summary (jobs/digest.jobs.js)
 *   SMS          — critical alerts by text (sms.provider.js), written but off
 *
 * No mail and no SMS leave the machine: the mailer and the gateway are stubbed.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const mailer = require('../src/utils/email.utils');
const notifications = require('../src/modules/notifications/notification.service');
const sms = require('../src/modules/notifications/sms.provider');
const { sendEmailDigests } = require('../src/jobs/digest.jobs');

let user; let quiet;

async function makeUser({ phone = null } = {}) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, phone, password_hash, role, is_verified)
     VALUES ('Digest Test', $1, $2, 'x', 'landowner', TRUE) RETURNING id, role, email`,
    [`digest-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, phone],
  );
  const u = rows[0];
  return { id: u.id, email: u.email, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const setPrefs = (u, prefs) => pool.query(
  `INSERT INTO notification_preferences (user_id, push_alerts, email_digest, sms_alerts,
     quiet_hours_start, quiet_hours_end)
   VALUES ($1, $2, $3, $4, $5, $6)
   ON CONFLICT (user_id) DO UPDATE SET push_alerts = $2, email_digest = $3, sms_alerts = $4,
     quiet_hours_start = $5, quiet_hours_end = $6`,
  [u.id, prefs.push ?? true, prefs.email ?? true, prefs.sms ?? false,
   prefs.quietStart ?? null, prefs.quietEnd ?? null],
);

// 19:00 in Karachi is 14:00 UTC.
const AT_7PM = new Date('2026-10-13T14:00:00Z');
const ours = () => [user.id, quiet.id];

beforeAll(async () => {
  user = await makeUser({ phone: `0300${String(Date.now()).slice(-7)}` });
  quiet = await makeUser();
});

afterAll(async () => {
  for (const u of [user, quiet]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

beforeEach(async () => {
  jest.restoreAllMocks();
  for (const u of [user, quiet]) {
    await pool.query('DELETE FROM notifications WHERE user_id = $1', [u.id]);
    await pool.query('DELETE FROM notification_preferences WHERE user_id = $1', [u.id]);
    await pool.query('DELETE FROM email_digests WHERE user_id = $1', [u.id]);
  }
});

/** Notifications created "today" relative to the 7 PM clock. */
async function seed(u, rows) {
  for (const [type, title, hoursBefore7pm] of rows) {
    await pool.query(
      `INSERT INTO notifications (user_id, type, title, body, created_at)
       VALUES ($1, $2, $3, 'detail', $4)`,
      [u.id, type, title, new Date(AT_7PM.getTime() - hoursBefore7pm * 3600 * 1000)],
    );
  }
}

describe('the 7 PM email summary', () => {
  it('waits for 7 PM Karachi time', async () => {
    const send = jest.spyOn(mailer, 'sendDigestEmail').mockResolvedValue();
    const res = await sendEmailDigests({ now: new Date('2026-10-13T09:00:00Z'), userIds: ours() });
    expect(res.skipped).toMatch(/7pm/);
    expect(send).not.toHaveBeenCalled();
  });

  it('groups the day and lists what happened, newest first', async () => {
    const send = jest.spyOn(mailer, 'sendDigestEmail').mockResolvedValue();
    await seed(user, [
      ['weather_alert', 'Storm tonight', 2],
      ['task_assigned', 'Spray the east block', 5],
      ['expense_submitted', 'Diesel PKR 18,500', 6],
      ['message_received', 'Bilal — Plot A', 1],
      ['task_approved', 'Irrigation done', 30], // yesterday: not in today's summary
    ]);

    const res = await sendEmailDigests({ now: AT_7PM, userIds: ours() });
    expect(res.sent).toBe(1);

    const [to, digest] = send.mock.calls[0];
    expect(to).toBe(user.email);
    expect(digest.total).toBe(4);
    expect(digest.groups).toEqual([
      { label: 'alerts', count: 1 },
      { label: 'task updates', count: 1 },
      { label: 'money updates', count: 1 },
      { label: 'messages', count: 1 },
    ]);
    expect(digest.items[0].title).toBe('Bilal — Plot A');
    expect(digest.date).toBe('2026-10-13');
  });

  it('sends nothing on a day with nothing new', async () => {
    const send = jest.spyOn(mailer, 'sendDigestEmail').mockResolvedValue();
    const res = await sendEmailDigests({ now: AT_7PM, userIds: ours() });
    expect(res.empty).toBe(2);
    expect(send).not.toHaveBeenCalled();
  });

  it('respects the Email switch', async () => {
    const send = jest.spyOn(mailer, 'sendDigestEmail').mockResolvedValue();
    await seed(user, [['task_assigned', 'A task', 1]]);
    await setPrefs(user, { email: false });
    await sendEmailDigests({ now: AT_7PM, userIds: ours() });
    expect(send).not.toHaveBeenCalled();
  });

  it('never mails anyone twice the same day — and retries one that failed', async () => {
    await seed(user, [['task_assigned', 'A task', 1]]);
    const failing = jest.spyOn(mailer, 'sendDigestEmail').mockRejectedValueOnce(new Error('SMTP down'));
    const first = await sendEmailDigests({ now: AT_7PM, userIds: ours() });
    expect(first.failed).toBe(1);

    failing.mockResolvedValue();
    const retry = await sendEmailDigests({ now: AT_7PM, userIds: ours() });
    expect(retry.sent).toBe(1);

    const again = await sendEmailDigests({ now: AT_7PM, userIds: ours() });
    expect(again.sent).toBe(0);
    expect(again.already).toBe(1);
  });

  it('the email reads well, and escapes what users wrote', () => {
    const mail = mailer.buildDigestEmail({
      name: 'Rana <b>Akbar</b>', date: '2026-10-13',
      groups: [{ label: 'alerts', count: 1 }, { label: 'task updates', count: 2 }],
      items: [{ title: 'Storm <script>', body: 'Cancel spraying', created_at: AT_7PM }],
      total: 3, unread: 2,
    });
    expect(mail.subject).toBe('Cropsify — your farm today: 3 updates');
    expect(mail.html).toContain('1 alerts · 2 task updates');
    expect(mail.html).toContain('Storm &lt;script&gt;');
    expect(mail.html).not.toContain('<script>');
    expect(mail.html).toContain('…and 2 more in the app.');
    expect(mail.html).toContain('2 unread');
    expect(mail.text).toContain('19:00  Storm <script> — Cancel spraying');
  });
});

describe('SMS for critical alerts (written, switched off)', () => {
  const smsLines = (spy) => spy.mock.calls.map((c) => String(c[0])).filter((l) => l.startsWith('[sms]'));

  it('formats Pakistani numbers for the gateway, and refuses anything else', () => {
    expect(sms.toE164('03001234567')).toBe('+923001234567');
    expect(sms.toE164('0300-123 4567')).toBe('+923001234567');
    expect(sms.toE164('923001234567')).toBe('+923001234567');
    expect(sms.toE164('+923001234567')).toBe('+923001234567');
    expect(sms.toE164('0423456789')).toBeNull(); // a landline
    expect(sms.toE164(null)).toBeNull();
  });

  it('fits one SMS', () => {
    const text = sms.formatSms('Storm expected — 60 mm', 'x'.repeat(300));
    expect(text.length).toBe(sms.MAX_SMS_CHARS);
    expect(text.startsWith('Cropsify: Storm expected — 60 mm. ')).toBe(true);
  });

  it('with no gateway configured, says what it would have sent — and sends nothing', async () => {
    await setPrefs(user, { sms: true });
    const send = jest.spyOn(sms, 'send');
    const log = jest.spyOn(console, 'log').mockImplementation(() => {});

    await notifications.notify(user.id, 'weather_alert', { title: 'Storm tonight', body: 'Cancel spraying' });
    await notifications.pendingPush();

    expect(send).not.toHaveBeenCalled();
    const lines = smsLines(log);
    expect(lines).toHaveLength(1);
    expect(lines[0]).toContain('would text +92300');
    expect(lines[0]).toContain('Cropsify: Storm tonight. Cancel spraying');
  });

  it('with a gateway, sends critical alerts only, and only when the switch is on', async () => {
    jest.spyOn(sms, 'isConfigured').mockReturnValue(true);
    const send = jest.spyOn(sms, 'send').mockResolvedValue('SM123');

    await notifications.notify(user.id, 'weather_alert', { title: 'Off by default' });
    await notifications.pendingPush();
    expect(send).not.toHaveBeenCalled(); // SMS switch is off unless turned on

    await setPrefs(user, { sms: true });
    await notifications.notify(user.id, 'task_assigned', { title: 'Routine' });
    await notifications.pendingPush();
    expect(send).not.toHaveBeenCalled(); // not critical

    await notifications.notify(user.id, 'disease_detected', { title: 'Leaf rust, 91%' });
    await notifications.pendingPush();
    expect(send).toHaveBeenCalledWith(expect.stringMatching(/^\+923\d{9}$/), 'Cropsify: Leaf rust, 91%');
  });

  it('a user without a mobile number is skipped', async () => {
    await setPrefs(quiet, { sms: true });
    jest.spyOn(sms, 'isConfigured').mockReturnValue(true);
    const send = jest.spyOn(sms, 'send').mockResolvedValue('SM1');
    await notifications.notify(quiet.id, 'weather_alert', { title: 'Storm' });
    await notifications.pendingPush();
    expect(send).not.toHaveBeenCalled();
  });

  it('speaks Twilio: one form POST with Basic auth', async () => {
    const env = { ...process.env };
    process.env.TWILIO_ACCOUNT_SID = 'ACtest';
    process.env.TWILIO_AUTH_TOKEN = 'secret';
    process.env.TWILIO_FROM = '+15005550006';
    const fetchSpy = jest.spyOn(global, 'fetch').mockResolvedValue(
      { ok: true, json: async () => ({ sid: 'SM42' }) });

    expect(await sms.send('+923001234567', 'Cropsify: test')).toBe('SM42');
    const [url, init] = fetchSpy.mock.calls[0];
    expect(url).toBe(`${sms.API_BASE}/Accounts/ACtest/Messages.json`);
    expect(init.method).toBe('POST');
    expect(init.headers.Authorization).toBe(`Basic ${Buffer.from('ACtest:secret').toString('base64')}`);
    expect(String(init.body)).toBe('To=%2B923001234567&From=%2B15005550006&Body=Cropsify%3A+test');

    process.env = env;
  });
});

describe('GET /users/me/notifications — what each switch can do here', () => {
  it('returns the preferences and which channels this server can deliver on', async () => {
    const res = await request(app).get('/api/v1/users/me/notifications')
      .set('Authorization', `Bearer ${user.token}`);
    expect(res.status).toBe(200);
    expect(res.body.data.channels).toEqual(expect.objectContaining({
      sms: false, phone: true,
    }));
    expect(typeof res.body.data.channels.push).toBe('boolean');
    expect(typeof res.body.data.channels.email).toBe('boolean');
  });

  it('a user without a phone is told SMS has nowhere to go', async () => {
    const res = await request(app).get('/api/v1/users/me/notifications')
      .set('Authorization', `Bearer ${quiet.token}`);
    expect(res.body.data.channels.phone).toBe(false);
  });
});
