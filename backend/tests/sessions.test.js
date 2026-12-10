/**
 * Security & devices: every phone signed in to an account, and logging them out.
 *
 * A session is one sign-in on one phone. It survives token refreshes, carries
 * the phone's name and approximate place, and logging it out stops that phone
 * at once — its next request is refused — and stops its push notifications.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { hashPassword } = require('../src/utils/hash.utils');
const { signAccessToken } = require('../src/utils/jwt.utils');
const ipLocation = require('../src/modules/auth/ip.location');

const PASSWORD = 'Str0ng!Passw0rd';
let user; let other;

async function makeUser() {
  const email = `sess-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`;
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ('Session Test', $1, $2, 'landowner', TRUE) RETURNING id, email`,
    [email, await hashPassword(PASSWORD)],
  );
  return rows[0];
}

/** Sign in from a "phone" and return its tokens. `deviceId` is the app's install id. */
async function signIn(u, deviceName, deviceId) {
  const res = await request(app).post('/api/v1/auth/login')
    .send({ identifier: u.email, password: PASSWORD, deviceName, ...(deviceId && { deviceId }) });
  expect(res.status).toBe(200);
  return { access: res.body.data.accessToken, refresh: res.body.data.refreshToken };
}

const as = (t) => ({
  get: (p) => request(app).get(p).set('Authorization', `Bearer ${t.access}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${t.access}`).send(b),
  put: (p, b) => request(app).put(p).set('Authorization', `Bearer ${t.access}`).send(b),
  del: (p) => request(app).delete(p).set('Authorization', `Bearer ${t.access}`),
});

beforeAll(async () => {
  user = await makeUser();
  other = await makeUser();
});

afterAll(async () => {
  for (const u of [user, other]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

beforeEach(async () => {
  await pool.query('DELETE FROM refresh_tokens WHERE user_id = ANY($1)', [[user.id, other.id]]);
  await pool.query('DELETE FROM device_tokens WHERE user_id = ANY($1)', [[user.id, other.id]]);
});

describe('a failed sign-in says why', () => {
  it('an email with no account is ACCOUNT_NOT_FOUND, so the app can offer "Create account"', async () => {
    const res = await request(app).post('/api/v1/auth/login')
      .send({ identifier: `nobody-${Date.now()}@example.test`, password: PASSWORD });
    expect(res.status).toBe(404);
    expect(res.body.success).toBe(false);
    expect(res.body.code).toBe('ACCOUNT_NOT_FOUND');
  });

  it('a phone with no account is ACCOUNT_NOT_FOUND too', async () => {
    const res = await request(app).post('/api/v1/auth/login')
      .send({ identifier: '03009999999', password: PASSWORD });
    expect(res.status).toBe(404);
    expect(res.body.code).toBe('ACCOUNT_NOT_FOUND');
  });

  it('a wrong password for a real account stays INVALID_CREDENTIALS, with attempts left', async () => {
    const res = await request(app).post('/api/v1/auth/login')
      .send({ identifier: other.email, password: 'Wr0ng!Passw0rd' });
    expect(res.status).toBe(401);
    expect(res.body.code).toBe('INVALID_CREDENTIALS');
    expect(res.body.attemptsRemaining).toBeGreaterThan(0);
    await pool.query('UPDATE users SET failed_attempts = 0 WHERE id = $1', [other.id]);
  });
});

describe('forgot password checks the email first', () => {
  for (const path of ['/api/v1/auth/forgot-password', '/api/v1/auth/forgot-password-otp']) {
    it(`${path}: an email with no account is ACCOUNT_NOT_FOUND, and nothing is sent`, async () => {
      const res = await request(app).post(path).send({ email: `nobody-${Date.now()}@example.test` });
      expect(res.status).toBe(404);
      expect(res.body.code).toBe('ACCOUNT_NOT_FOUND');
    });
  }

  it('a registered email gets its link, and is told where it went', async () => {
    const res = await request(app).post('/api/v1/auth/forgot-password').send({ email: other.email });
    expect(res.status).toBe(200);
    expect(res.body.message).toContain(other.email);
    const { rows } = await pool.query('SELECT COUNT(*)::int AS n FROM password_resets WHERE user_id = $1', [other.id]);
    expect(rows[0].n).toBeGreaterThan(0);
  });
});

describe('the list of signed-in devices', () => {
  it('shows each phone with its name and login time, this one first and marked', async () => {
    const pixel = await signIn(user, 'Google Pixel 7 · Android 14');
    const samsung = await signIn(user, 'Samsung Galaxy A51 · Android 13');

    const res = await as(samsung).get('/api/v1/auth/sessions');
    expect(res.status).toBe(200);
    const list = res.body.data.sessions;
    expect(list).toHaveLength(2);
    expect(list[0]).toEqual(expect.objectContaining({
      deviceName: 'Samsung Galaxy A51 · Android 13', current: true,
    }));
    expect(list[1]).toEqual(expect.objectContaining({
      deviceName: 'Google Pixel 7 · Android 14', current: false,
    }));
    expect(new Date(list[0].startedAt).getTime()).toBeGreaterThan(Date.now() - 60000);
    expect(pixel).toBeTruthy();
  });

  it('a token refresh is the same phone, not a new one', async () => {
    const phone = await signIn(user, 'Phone A');
    const before = (await as(phone).get('/api/v1/auth/sessions')).body.data.sessions[0];

    const refreshed = await request(app).post('/api/v1/auth/refresh').send({ refreshToken: phone.refresh });
    expect(refreshed.status).toBe(200);
    const next = { access: refreshed.body.data.accessToken };
    const after = (await as(next).get('/api/v1/auth/sessions')).body.data.sessions;

    expect(after).toHaveLength(1);
    expect(after[0].id).toBe(before.id);
    expect(after[0].startedAt).toBe(before.startedAt);
    expect(after[0].deviceName).toBe('Phone A');
    expect(after[0].current).toBe(true);
  });

  it('shows nobody else\'s devices', async () => {
    const mine = await signIn(user, 'Mine');
    await signIn(other, 'Theirs');
    const list = (await as(mine).get('/api/v1/auth/sessions')).body.data.sessions;
    expect(list.map((s) => s.deviceName)).toEqual(['Mine']);
  });
});

describe('signing in again on the same phone', () => {
  const REDMI = 'Xiaomi Redmi Note 13 · Android 15';
  const installA = 'a'.repeat(32);
  const installB = 'b'.repeat(32);
  const names = async (t) => (await as(t).get('/api/v1/auth/sessions')).body.data.sessions
    .map((s) => s.deviceName);

  it('lists the phone once, however many times it signs in', async () => {
    await signIn(user, REDMI, installA);
    await signIn(user, REDMI, installA);
    await signIn(user, REDMI, installA);
    const latest = await signIn(user, REDMI, installA);
    expect(await names(latest)).toEqual([REDMI]);
  });

  it('the replaced sign-in is ended, and its push registration with it', async () => {
    const old = await signIn(user, REDMI, installA);
    await as(old).post('/api/v1/notifications/devices', { token: `fcm-old-${'z'.repeat(40)}`, platform: 'android' });
    await signIn(user, REDMI, installA);
    expect((await request(app).post('/api/v1/auth/refresh').send({ refreshToken: old.refresh })).status)
      .toBe(401);
    const { rows } = await pool.query('SELECT COUNT(*)::int c FROM device_tokens WHERE user_id = $1', [user.id]);
    expect(rows[0].c).toBe(0);
  });

  it('is still one phone after a token refresh, and after an Android update renames it', async () => {
    const phone = await signIn(user, REDMI, installA);
    await request(app).post('/api/v1/auth/refresh').send({ refreshToken: phone.refresh });
    const updated = await signIn(user, 'Xiaomi Redmi Note 13 · Android 16', installA);
    expect(await names(updated)).toEqual(['Xiaomi Redmi Note 13 · Android 16']);
  });

  it('a reinstall (new install id, same model) replaces the old entry too', async () => {
    await signIn(user, REDMI, installA);
    const reinstalled = await signIn(user, REDMI, installB);
    expect(await names(reinstalled)).toEqual([REDMI]);
  });

  it('keeps two different phones, and does not join phones by a generic name', async () => {
    await signIn(user, 'Samsung Galaxy A51 · Android 13', installA);
    await signIn(user, 'Android phone', 'c'.repeat(32));
    const redmi = await signIn(user, REDMI, installB);
    const other2 = await signIn(user, 'Android phone', 'd'.repeat(32));
    expect((await names(other2)).sort()).toEqual(
      ['Android phone', 'Android phone', 'Samsung Galaxy A51 · Android 13', REDMI].sort());
    expect(redmi).toBeTruthy();
  });

  it('never touches another account on the same phone', async () => {
    const theirs = await signIn(other, REDMI, installA);
    await signIn(user, REDMI, installA);
    expect(await names(theirs)).toEqual([REDMI]);
  });

  it('without an install id (web panel, older app) each sign-in stays its own', async () => {
    await signIn(user, REDMI);
    const second = await signIn(user, REDMI);
    expect(await names(second)).toEqual([REDMI, REDMI]);
  });

  it('refuses a malformed install id', async () => {
    const res = await request(app).post('/api/v1/auth/login')
      .send({ identifier: user.email, password: PASSWORD, deviceName: REDMI, deviceId: 'bad id!' });
    expect(res.status).toBe(422);
    expect(res.body.errors).toEqual(expect.arrayContaining([expect.objectContaining({ field: 'deviceId' })]));
  });
});

describe('logging devices out', () => {
  it('"log out all other devices" keeps this phone and stops the others at once', async () => {
    const lost = await signIn(user, 'Old phone');
    const tablet = await signIn(user, 'Tablet');
    const mine = await signIn(user, 'My phone');

    // The other phone was working a moment ago.
    expect((await as(lost).get('/api/v1/auth/sessions')).status).toBe(200);

    const res = await as(mine).post('/api/v1/auth/sessions/logout-others', {});
    expect(res.status).toBe(200);
    expect(res.body.data.count).toBe(2);

    // Not in 15 minutes — now.
    const refused = await as(lost).get('/api/v1/notifications');
    expect(refused.status).toBe(401);
    expect(refused.body.code).toBe('SESSION_ENDED');
    expect((await as(tablet).get('/api/v1/notifications')).status).toBe(401);
    // Nor can it get new tokens.
    expect((await request(app).post('/api/v1/auth/refresh').send({ refreshToken: lost.refresh })).status)
      .toBe(401);

    // This phone carries on.
    const list = (await as(mine).get('/api/v1/auth/sessions')).body.data.sessions;
    expect(list.map((s) => s.deviceName)).toEqual(['My phone']);
  });

  it('logs one device out from the list', async () => {
    const lost = await signIn(user, 'Lost phone');
    const mine = await signIn(user, 'My phone');
    const target = (await as(mine).get('/api/v1/auth/sessions')).body.data.sessions
      .find((s) => s.deviceName === 'Lost phone');

    expect((await as(mine).del(`/api/v1/auth/sessions/${target.id}`)).status).toBe(200);
    expect((await as(lost).get('/api/v1/notifications')).status).toBe(401);
    expect((await as(mine).get('/api/v1/notifications')).status).toBe(200);
  });

  it('cannot log out someone else\'s device', async () => {
    const theirs = await signIn(other, 'Their phone');
    const theirId = (await as(theirs).get('/api/v1/auth/sessions')).body.data.sessions[0].id;
    const mine = await signIn(user, 'My phone');

    expect((await as(mine).del(`/api/v1/auth/sessions/${theirId}`)).status).toBe(404);
    expect((await as(theirs).get('/api/v1/notifications')).status).toBe(200);
  });

  it('a logged-out phone stops receiving push notifications', async () => {
    const lost = await signIn(user, 'Lost phone');
    const mine = await signIn(user, 'My phone');
    const token = (n) => `fcm-${n}-${'x'.repeat(40)}`;
    await as(lost).post('/api/v1/notifications/devices', { token: token('lost'), platform: 'android' });
    await as(mine).post('/api/v1/notifications/devices', { token: token('mine'), platform: 'android' });

    await as(mine).post('/api/v1/auth/sessions/logout-others', {});
    const { rows } = await pool.query('SELECT token FROM device_tokens WHERE user_id = $1', [user.id]);
    expect(rows.map((r) => r.token)).toEqual([token('mine')]);
  });

  it('signing out of this phone ends its session and its push registration', async () => {
    const phone = await signIn(user, 'Phone');
    await as(phone).post('/api/v1/notifications/devices', { token: `fcm-p-${'y'.repeat(40)}`, platform: 'android' });
    const res = await as(phone).post('/api/v1/auth/logout', { refreshToken: phone.refresh });
    expect(res.status).toBe(200);
    expect((await as(phone).get('/api/v1/notifications')).status).toBe(401);
    const { rows } = await pool.query('SELECT COUNT(*)::int c FROM device_tokens WHERE user_id = $1', [user.id]);
    expect(rows[0].c).toBe(0);
  });

  it('signing out with the refresh token makes that refresh token useless', async () => {
    const browser = await signIn(user, 'Web panel');
    expect((await as(browser).post('/api/v1/auth/logout', { refreshToken: browser.refresh })).status).toBe(200);
    const again = await request(app).post('/api/v1/auth/refresh').send({ refreshToken: browser.refresh });
    expect(again.status).toBe(401);
  });

  it('signing out with a refresh token already swapped by a refresh still ends the session', async () => {
    // The web panel reads its refresh token, then its interceptor refreshes an expired access
    // token before the logout request goes out: the server is sent the replaced token.
    const browser = await signIn(user, 'Web panel');
    const refreshed = await request(app).post('/api/v1/auth/refresh').send({ refreshToken: browser.refresh });
    expect(refreshed.status).toBe(200);
    const current = { access: refreshed.body.data.accessToken, refresh: refreshed.body.data.refreshToken };

    expect((await as(current).post('/api/v1/auth/logout', { refreshToken: browser.refresh })).status).toBe(200);
    const withNew = await request(app).post('/api/v1/auth/refresh').send({ refreshToken: current.refresh });
    expect(withNew.status).toBe(401);
    expect((await as(current).get('/api/v1/notifications')).status).toBe(401);
  });

  it('a token from before sessions existed still works until it expires', async () => {
    const legacy = { access: signAccessToken({ sub: user.id, role: 'landowner', email: user.email }) };
    expect((await as(legacy).get('/api/v1/notifications')).status).toBe(200);
  });
});

describe('where a device is', () => {
  it('the phone reports its GPS city, and it shows in the list', async () => {
    const phone = await signIn(user, 'Phone');
    const res = await as(phone).put('/api/v1/auth/sessions/current/location', { location: 'Islamabad, Pakistan' });
    expect(res.status).toBe(200);
    const list = (await as(phone).get('/api/v1/auth/sessions')).body.data.sessions;
    expect(list[0].location).toBe('Islamabad, Pakistan');
  });

  it('a GPS city is never overwritten by an IP guess', async () => {
    const phone = await signIn(user, 'Phone');
    const sid = (await as(phone).get('/api/v1/auth/sessions')).body.data.sessions[0].id;
    await as(phone).put('/api/v1/auth/sessions/current/location', { location: 'Islamabad, Pakistan' });
    await require('../src/modules/auth/auth.repository').setSessionLocation(sid, 'Karachi, Pakistan', 'ip');
    const list = (await as(phone).get('/api/v1/auth/sessions')).body.data.sessions;
    expect(list[0].location).toBe('Islamabad, Pakistan');
  });

  it('never looks up a private or local address', () => {
    for (const ip of ['127.0.0.1', '10.0.2.2', '192.168.1.20', '172.18.0.1', '::1', '::ffff:192.168.0.5',
      '100.64.1.1']) {
      expect(ipLocation.isPublicIp(ip)).toBe(false);
    }
    expect(ipLocation.isPublicIp('39.32.10.5')).toBe(true);
    expect(ipLocation.isPublicIp('::ffff:39.32.10.5')).toBe(true);
  });
});
