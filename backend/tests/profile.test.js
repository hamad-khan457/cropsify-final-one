/**
 * The profile a user edits about themselves: name, qualification, picture,
 * password and email.
 *
 * The email change is two steps — a code mailed to the new address, then the
 * code back — and the account keeps its old email until the second step. No
 * mail leaves the machine: the mailer is stubbed and the code read from it.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { hashPassword } = require('../src/utils/hash.utils');
const { signAccessToken } = require('../src/utils/jwt.utils');
const mailer = require('../src/utils/email.utils');

const PASSWORD = 'Str0ngPassw0rd';
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(64, 1)]);
const PDF = Buffer.concat([Buffer.from('%PDF-1.7\n'), Buffer.alloc(64, 3)]);

const users = [];
const uniq = () => `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;

async function makeUser() {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ('Profile Test', $1, $2, 'landowner', TRUE) RETURNING id, role, email`,
    [`profile-${uniq()}@example.test`, await hashPassword(PASSWORD)],
  );
  const u = rows[0];
  users.push(u.id);
  return { ...u, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get: (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  put: (p, b) => request(app).put(p).set('Authorization', `Bearer ${u.token}`).send(b),
  patch: (p, b) => request(app).patch(p).set('Authorization', `Bearer ${u.token}`).send(b),
  del: (p) => request(app).delete(p).set('Authorization', `Bearer ${u.token}`),
});

async function upload(u, buffer = JPEG, kind = 'profile_photo', type = 'image/jpeg') {
  const res = await request(app).post('/api/v1/attachments')
    .set('Authorization', `Bearer ${u.token}`)
    .field('kind', kind)
    .attach('file', buffer, { filename: 'me.jpg', contentType: type });
  return res;
}

let sendCode;
beforeEach(() => {
  sendCode = jest.spyOn(mailer, 'sendEmailChangeOtpEmail').mockResolvedValue();
  jest.spyOn(mailer, 'sendEmailChangedNotice').mockResolvedValue();
});
afterEach(() => jest.restoreAllMocks());

afterAll(async () => {
  if (users.length) await pool.query('DELETE FROM users WHERE id = ANY($1)', [users]);
  await pool.end();
});

describe('name and qualification', () => {
  it('saves both and returns them with the profile', async () => {
    const u = await makeUser();
    const res = await as(u).patch('/api/v1/users/me', { fullName: 'Ayesha Malik', qualification: 'BSc Agriculture' });
    expect(res.status).toBe(200);
    expect(res.body.data.user).toEqual(expect.objectContaining({
      full_name: 'Ayesha Malik', qualification: 'BSc Agriculture', email: u.email, is_verified: true,
    }));

    const me = await as(u).get('/api/v1/users/me');
    expect(me.body.data.profile.qualification).toBe('BSc Agriculture');
  });

  it('leaves the qualification alone when it is not sent, and clears it when sent empty', async () => {
    const u = await makeUser();
    await as(u).patch('/api/v1/users/me', { qualification: 'FA' });

    const nameOnly = await as(u).patch('/api/v1/users/me', { fullName: 'New Name' });
    expect(nameOnly.body.data.user.qualification).toBe('FA');

    const cleared = await as(u).patch('/api/v1/users/me', { qualification: '' });
    expect(cleared.body.data.user.qualification).toBeNull();
  });

  it('refuses a qualification over 120 characters, naming the field', async () => {
    const u = await makeUser();
    const res = await as(u).patch('/api/v1/users/me', { qualification: 'x'.repeat(121) });
    expect(res.status).toBe(422);
    expect(res.body.errors).toEqual([expect.objectContaining({ field: 'qualification' })]);
  });
});

describe('profile picture', () => {
  it('uses an uploaded photo, and replacing it deletes the old one', async () => {
    const u = await makeUser();
    const first = (await upload(u)).body.data.attachment.id;
    const set = await as(u).put('/api/v1/users/me/photo', { attachmentId: first });
    expect(set.status).toBe(200);
    expect(set.body.data.user.photo_id).toBe(first);
    expect(set.body.data.user).not.toHaveProperty('previous_photo_id');

    const second = (await upload(u)).body.data.attachment.id;
    await as(u).put('/api/v1/users/me/photo', { attachmentId: second });
    const { rows } = await pool.query('SELECT id FROM attachments WHERE id = ANY($1)', [[first, second]]);
    expect(rows.map((r) => r.id)).toEqual([second]);

    const me = await as(u).get('/api/v1/users/me');
    expect(me.body.data.profile.photo_id).toBe(second);
  });

  it('comes back with a fresh sign-in, by email or by phone', async () => {
    const u = await makeUser();
    const phone = `03${String(Date.now()).slice(-9)}`;
    await pool.query('UPDATE users SET phone = $2 WHERE id = $1', [u.id, phone]);
    const id = (await upload(u)).body.data.attachment.id;
    await as(u).put('/api/v1/users/me/photo', { attachmentId: id });

    for (const identifier of [u.email, phone]) {
      const login = await request(app).post('/api/v1/auth/login').send({ identifier, password: PASSWORD });
      expect(login.status).toBe(200);
      expect(login.body.data.user.photo_id).toBe(id);
    }
  });

  it('removing it clears the account and deletes the file', async () => {
    const u = await makeUser();
    const id = (await upload(u)).body.data.attachment.id;
    await as(u).put('/api/v1/users/me/photo', { attachmentId: id });

    const res = await as(u).del('/api/v1/users/me/photo');
    expect(res.status).toBe(200);
    expect(res.body.data.user.photo_id).toBeNull();
    const { rows } = await pool.query('SELECT 1 FROM attachments WHERE id = $1', [id]);
    expect(rows).toHaveLength(0);
  });

  it('will not use someone else\'s photo, or a file uploaded for something else', async () => {
    const u = await makeUser();
    const stranger = await makeUser();
    const theirs = (await upload(stranger)).body.data.attachment.id;
    const receipt = (await upload(u, JPEG, 'expense_receipt')).body.data.attachment.id;

    for (const attachmentId of [theirs, receipt]) {
      const res = await as(u).put('/api/v1/users/me/photo', { attachmentId });
      expect(res.status).toBe(404);
      expect(res.body.errors).toEqual([expect.objectContaining({ field: 'attachmentId' })]);
    }
  });

  it('a profile photo must be an image', async () => {
    const u = await makeUser();
    const res = await upload(u, PDF, 'profile_photo', 'application/pdf');
    expect(res.status).toBe(422);
  });

  it('a landowner hiring sees the manager\'s picture and qualification', async () => {
    const manager = await makeUser();
    const name = `Hire Me ${uniq()}`;
    await pool.query("UPDATE users SET role = 'manager', full_name = $2 WHERE id = $1", [manager.id, name]);
    await as(manager).patch('/api/v1/users/me', { qualification: 'BSc (Hons) Agriculture' });
    const photo = (await upload(manager)).body.data.attachment.id;
    await as(manager).put('/api/v1/users/me/photo', { attachmentId: photo });

    const landowner = await makeUser();
    const found = await as(landowner).get(`/api/v1/managers/search?q=${encodeURIComponent(name)}`);
    expect(found.body.data.managers).toEqual([expect.objectContaining({
      id: manager.id, photo_id: photo, qualification: 'BSc (Hons) Agriculture',
    })]);
    const profile = await as(landowner).get(`/api/v1/managers/${manager.id}`);
    expect(profile.body.data.manager.photo_id).toBe(photo);

    const file = await as(landowner).get(`/api/v1/attachments/${photo}/file`);
    expect(file.status).toBe(200);
    expect(file.headers['content-type']).toMatch(/image\/jpeg/);
    expect(Buffer.compare(file.body, JPEG)).toBe(0);
  });

  it('an upload that is not anyone\'s current picture stays private', async () => {
    const u = await makeUser();
    const stranger = await makeUser();
    const unused = (await upload(u)).body.data.attachment.id;
    expect((await as(stranger).get(`/api/v1/attachments/${unused}/file`)).status).toBe(404);

    // Once replaced, the old picture is gone for everyone, owner included.
    const current = (await upload(u)).body.data.attachment.id;
    await as(u).put('/api/v1/users/me/photo', { attachmentId: unused });
    await as(u).put('/api/v1/users/me/photo', { attachmentId: current });
    expect((await as(stranger).get(`/api/v1/attachments/${unused}/file`)).status).toBe(404);
    expect((await as(stranger).get(`/api/v1/attachments/${current}/file`)).status).toBe(200);
  });
});

describe('changing the password', () => {
  it('needs the current password, then the new one works for sign-in', async () => {
    const u = await makeUser();
    const wrong = await as(u).put('/api/v1/users/me/password', { currentPassword: 'Nope12345', newPassword: 'Fresh1Password' });
    expect(wrong.status).toBe(400);
    expect(wrong.body.errors).toEqual([expect.objectContaining({ field: 'currentPassword' })]);

    const ok = await as(u).put('/api/v1/users/me/password', { currentPassword: PASSWORD, newPassword: 'Fresh1Password' });
    expect(ok.status).toBe(200);
    const login = await request(app).post('/api/v1/auth/login').send({ identifier: u.email, password: 'Fresh1Password' });
    expect(login.status).toBe(200);
  });

  it('refuses the same password again', async () => {
    const u = await makeUser();
    const res = await as(u).put('/api/v1/users/me/password', { currentPassword: PASSWORD, newPassword: PASSWORD });
    expect(res.status).toBe(422);
    expect(res.body.errors).toEqual([expect.objectContaining({ field: 'newPassword' })]);
  });
});

describe('forgot password from the change-password screen', () => {
  const crypto = require('crypto');

  /** Sign in a "phone" for real, so it has a session the reset can spare. */
  async function signIn(u, password = PASSWORD) {
    const res = await request(app).post('/api/v1/auth/login').send({ identifier: u.email, password });
    expect(res.status).toBe(200);
    return { ...u, token: res.body.data.accessToken };
  }

  /** The emailed link's token is only stored hashed; give the pending reset one we know. */
  async function knownResetToken(userId) {
    const raw = crypto.randomBytes(16).toString('hex');
    const hash = crypto.createHash('sha256').update(raw).digest('hex');
    const { rowCount } = await pool.query(
      'UPDATE password_resets SET token_hash = $2 WHERE user_id = $1 AND is_used = FALSE', [userId, hash],
    );
    expect(rowCount).toBe(1);
    return raw;
  }

  it('sends the reset link to the account email, and the reset keeps this phone signed in', async () => {
    const u = await makeUser();
    const thisPhone = await signIn(u);
    const otherPhone = await signIn(u);

    const asked = await as(thisPhone).post('/api/v1/auth/forgot-password/me', {});
    expect(asked.status).toBe(200);
    expect(asked.body.data.email).toBe(u.email);

    const token = await knownResetToken(u.id);
    const reset = await request(app).post('/api/v1/auth/reset-password').send({ token, newPassword: 'Reset1Password' });
    expect(reset.status).toBe(200);

    // Back on the change-password screen: still signed in, and the new password is the current one.
    expect((await as(thisPhone).get('/api/v1/users/me')).status).toBe(200);
    const change = await as(thisPhone).put('/api/v1/users/me/password',
      { currentPassword: 'Reset1Password', newPassword: 'Final1Password' });
    expect(change.status).toBe(200);

    // Every other device is signed out.
    const other = await as(otherPhone).get('/api/v1/users/me');
    expect(other.status).toBe(401);
    expect(other.body.code).toBe('SESSION_ENDED');
  });

  it('the sign-in screen reset still signs every device out', async () => {
    const u = await makeUser();
    const phone = await signIn(u);
    await request(app).post('/api/v1/auth/forgot-password').send({ email: u.email });
    const token = await knownResetToken(u.id);
    await request(app).post('/api/v1/auth/reset-password').send({ token, newPassword: 'Reset1Password' });

    expect((await as(phone).get('/api/v1/users/me')).status).toBe(401);
  });

  it('needs a signed-in user', async () => {
    const res = await request(app).post('/api/v1/auth/forgot-password/me').send({});
    expect(res.status).toBe(401);
  });
});

describe('changing the email', () => {
  const codeSent = () => sendCode.mock.calls.at(-1)[1];

  it('mails a code to the new address and only moves the account once it comes back', async () => {
    const u = await makeUser();
    const newEmail = `moved-${uniq()}@example.test`;

    const asked = await as(u).post('/api/v1/users/me/email', { newEmail, password: PASSWORD });
    expect(asked.status).toBe(200);
    expect(asked.body.data.newEmail).toBe(newEmail);
    expect(sendCode).toHaveBeenCalledWith(newEmail, expect.stringMatching(/^\d{6}$/), 'Profile Test');

    // Not yet: the code has not come back.
    const before = await as(u).get('/api/v1/users/me');
    expect(before.body.data.profile.email).toBe(u.email);

    const done = await as(u).post('/api/v1/users/me/email/verify', { otp: codeSent() });
    expect(done.status).toBe(200);
    expect(done.body.data.user.email).toBe(newEmail);
    expect(mailer.sendEmailChangedNotice).toHaveBeenCalledWith(u.email, newEmail, 'Profile Test');

    const login = await request(app).post('/api/v1/auth/login').send({ identifier: newEmail, password: PASSWORD });
    expect(login.status).toBe(200);
  });

  it('needs the account password', async () => {
    const u = await makeUser();
    const res = await as(u).post('/api/v1/users/me/email', { newEmail: `x-${uniq()}@example.test`, password: 'wrong' });
    expect(res.status).toBe(400);
    expect(res.body.errors).toEqual([expect.objectContaining({ field: 'password' })]);
    expect(sendCode).not.toHaveBeenCalled();
  });

  it('refuses an address another account already has', async () => {
    const u = await makeUser();
    const other = await makeUser();
    const res = await as(u).post('/api/v1/users/me/email', { newEmail: other.email, password: PASSWORD });
    expect(res.status).toBe(409);
    expect(res.body.errors).toEqual([expect.objectContaining({ field: 'newEmail' })]);
  });

  it('a wrong code is refused, and three wrong codes end the request', async () => {
    const u = await makeUser();
    await as(u).post('/api/v1/users/me/email', { newEmail: `y-${uniq()}@example.test`, password: PASSWORD });
    const wrong = codeSent() === '000000' ? '111111' : '000000';

    const first = await as(u).post('/api/v1/users/me/email/verify', { otp: wrong });
    expect(first.status).toBe(400);
    expect(first.body.errors).toEqual([expect.objectContaining({ field: 'otp' })]);
    await as(u).post('/api/v1/users/me/email/verify', { otp: wrong });
    const third = await as(u).post('/api/v1/users/me/email/verify', { otp: wrong });
    expect(third.status).toBe(429);

    // Even the right code is no good now.
    const late = await as(u).post('/api/v1/users/me/email/verify', { otp: codeSent() });
    expect(late.status).toBe(400);
    const me = await as(u).get('/api/v1/users/me');
    expect(me.body.data.profile.email).toBe(u.email);
  });

  it('an expired code is refused', async () => {
    const u = await makeUser();
    await as(u).post('/api/v1/users/me/email', { newEmail: `z-${uniq()}@example.test`, password: PASSWORD });
    await pool.query(`UPDATE email_change_requests SET expires_at = NOW() - INTERVAL '1 minute' WHERE user_id = $1`, [u.id]);

    const res = await as(u).post('/api/v1/users/me/email/verify', { otp: codeSent() });
    expect(res.status).toBe(400);
    expect(res.body.code).toBe('OTP_EXPIRED');
  });

  it('if the code cannot be mailed, says so and leaves nothing pending', async () => {
    const u = await makeUser();
    sendCode.mockRejectedValue(new Error('SMTP down'));
    const res = await as(u).post('/api/v1/users/me/email', { newEmail: `w-${uniq()}@example.test`, password: PASSWORD });
    expect(res.status).toBe(503);
    const { rows } = await pool.query('SELECT 1 FROM email_change_requests WHERE user_id = $1', [u.id]);
    expect(rows).toHaveLength(0);
  });
});
