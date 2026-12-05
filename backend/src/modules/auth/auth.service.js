const crypto = require('crypto');
const repo = require('./auth.repository');
const { hashPassword, comparePassword } = require('../../utils/hash.utils');
const { generateOtp, otpExpiresAt } = require('../../utils/otp.utils');
const { buildTokenPair, hashToken, verifyRefreshToken } = require('../../utils/jwt.utils');
const { sendOtpEmail, sendPasswordResetEmail, sendPasswordResetOtpEmail } = require('../../utils/email.utils');
const ipLocation = require('./ip.location');

const MAX_FAILED          = parseInt(process.env.MAX_FAILED_LOGIN_ATTEMPTS  || '5');
const LOCK_MINUTES        = parseInt(process.env.ACCOUNT_LOCK_DURATION_MINUTES || '15');
const RESET_EXPIRES_MINUTES = parseInt(process.env.PASSWORD_RESET_EXPIRES_MINUTES || '15');
// Resends allowed AFTER the automatic send that registration performs, so the
// total number of codes a user can receive per window is this + 1.
const MAX_OTP_RESENDS     = parseInt(process.env.OTP_MAX_RESEND_ATTEMPTS    || '2');
const RESEND_COOLDOWN_MIN = parseInt(process.env.OTP_RESEND_COOLDOWN_MINUTES || '30');
// Wrong-code guesses allowed before a code is burned. Without this a
// 6-digit OTP is brute-forceable; the column existed but was never checked.
const MAX_OTP_ATTEMPTS    = parseInt(process.env.OTP_MAX_ATTEMPTS          || '3');

// ─── Registration ─────────────────────────────────────────────────────────────
// No row is written to the users table here. Data goes to pending_registrations
// only. The user row is created in verifyOtpByEmail once the OTP is confirmed.

async function register({ fullName, email, phone, cnic, password, role }) {
  // Check verified users
  const byEmail = await repo.findUserByEmail(email);
  if (byEmail) throw Object.assign(new Error('Account already exists with this email'), { statusCode: 409 });

  // Check phone/CNIC against verified users AND any OTHER pending entry
  const byPhone = await repo.findUserByPhone(phone);
  if (byPhone) throw Object.assign(new Error('Account already exists with this phone number'), { statusCode: 409 });
  const byCnic = await repo.findUserByCnic(cnic);
  if (byCnic) throw Object.assign(new Error('Account already exists with this CNIC'), { statusCode: 409 });

  // Phone and CNIC are UNIQUE on pending_registrations, and nothing prunes stale
  // rows -- so an unverified sign-up with a mistyped email would otherwise lock
  // that phone/CNIC out of registration forever. A pending row is not an
  // account, so let the same details supersede it: this is what "change my
  // email" does. Verified users are still a hard 409 above.
  const superseded = new Set();
  const pendingPhone = await repo.findPendingByPhone(phone);
  if (pendingPhone && pendingPhone.email !== email) superseded.add(pendingPhone.email);

  const pendingCnic = await repo.findPendingByCnic(cnic);
  if (pendingCnic && pendingCnic.email !== email) superseded.add(pendingCnic.email);

  for (const staleEmail of superseded) {
    await repo.deletePendingByEmail(staleEmail);
  }

  const passwordHash = await hashPassword(password);
  const otpCode  = generateOtp();
  const expiresAt = otpExpiresAt();

  // Save to pending_registrations (upsert so same email can retry)
  await repo.upsertPendingRegistration({
    fullName, email, phone, cnic, passwordHash, role,
    otpCode, otpExpiresAt: expiresAt,
  });

  await sendOtpEmail(email, otpCode, fullName);

  return { message: 'Registration initiated. Please verify your email with the OTP sent.' };
}

// ─── OTP Verification ─────────────────────────────────────────────────────────

// Used for password-reset and any non-registration OTP type (user already exists)
async function verifyOtp(userId, otpCode, otpType = 'email_verification') {
  const record = await repo.findValidOtp(userId, otpType);
  if (!record) throw Object.assign(new Error('OTP expired or not found'), { statusCode: 400 });

  if (record.attempts >= MAX_OTP_ATTEMPTS) {
    await repo.markOtpUsed(record.id);
    throw Object.assign(
      new Error('Too many incorrect attempts. Please request a new code.'),
      { statusCode: 429, details: { code: 'OTP_ATTEMPTS_EXCEEDED' } },
    );
  }

  if (record.otp_code !== otpCode) {
    await repo.incrementOtpAttempts(record.id);
    throw Object.assign(new Error('Invalid OTP'), { statusCode: 400 });
  }
  await repo.markOtpUsed(record.id);
  return { verified: true };
}

// Email-based entry point (used by the controller for ALL OTP types)
async function verifyOtpByEmail(email, otpCode, otpType = 'email_verification', client = {}) {
  if (otpType === 'email_verification') {
    // Registration path — user does NOT exist in users table yet
    const pending = await repo.findPendingByEmail(email);
    if (!pending) throw Object.assign(new Error('No pending registration found for this email'), { statusCode: 404 });

    if (new Date(pending.otp_expires_at) < new Date()) {
      throw Object.assign(new Error('OTP has expired. Please request a new one.'), { statusCode: 400 });
    }
    if ((pending.attempts ?? 0) >= MAX_OTP_ATTEMPTS) {
      throw Object.assign(
        new Error('Too many incorrect attempts. Please request a new code.'),
        { statusCode: 429, details: { code: 'OTP_ATTEMPTS_EXCEEDED' } },
      );
    }
    if (pending.otp_code !== otpCode) {
      const used = await repo.incrementPendingAttempts(email);
      const remaining = Math.max(0, MAX_OTP_ATTEMPTS - used);
      if (remaining === 0) {
        // Spent. Kill the code now rather than leaving a dead one ticking.
        await repo.expirePendingOtp(email);
        throw Object.assign(
          new Error('Too many incorrect attempts. Please request a new code.'),
          { statusCode: 429, details: { code: 'OTP_ATTEMPTS_EXCEEDED' } },
        );
      }
      throw Object.assign(new Error('Invalid OTP'), {
        statusCode: 400,
        details: { code: 'INVALID_OTP', attemptsRemaining: remaining },
      });
    }

    // OTP is valid — NOW create the user in the users table
    const user = await repo.createUser({
      fullName:     pending.full_name,
      email:        pending.email,
      phone:        pending.phone,
      cnic:         pending.cnic,
      passwordHash: pending.password_hash,
      role:         pending.role,
    });
    await repo.markUserVerified(user.id);
    // A manager may have registered this worker by phone before the account existed.
    await require('../workers/worker.service').linkWorkerAccount(user);

    // Clean up pending entry
    await repo.deletePendingByEmail(email);

    // A manager invited before they had an account picks up that access the
    // moment they finish signing up (FR4.4). Best effort by design: a failure
    // here must not undo a registration that otherwise succeeded, and the
    // landowner can always assign them directly.
    if (user.role === 'manager') {
      await require('../managers/manager.service')
        .claimInvitationsForNewManager(user.id, user.email);
    }

    // Auto-login — return tokens so the app skips the login step. It is a
    // sign-in like any other, so it opens a session on this phone.
    const tokens = await startSession({ ...user, is_verified: true }, client);

    return {
      verified:     true,
      accessToken:  tokens.accessToken,
      refreshToken: tokens.refreshToken,
      user: {
        id:          user.id,
        full_name:   user.full_name,
        email:       user.email,
        role:        user.role,
        is_verified: true,
        is_active:   user.is_active,
        created_at:  user.created_at,
      },
    };
  }

  // Non-registration OTP (password reset etc.) — user must already exist
  const user = await repo.findUserByEmail(email);
  if (!user) throw Object.assign(new Error('User not found'), { statusCode: 404 });
  return verifyOtp(user.id, otpCode, otpType);
}

// ─── OTP Resend ───────────────────────────────────────────────────────────────

// Used for password-reset resend (user already exists in users table)
async function resendOtp(userId, otpType = 'email_verification') {
  const resendCount = await repo.countOtpResends(userId, otpType);
  if (resendCount >= MAX_OTP_RESENDS) {
    throw Object.assign(
      new Error(
        `No codes left for now. Please wait up to ${RESEND_COOLDOWN_MIN} minutes before requesting another.`,
      ),
      { statusCode: 429 },
    );
  }
  const user = await repo.findUserById(userId);
  if (!user) throw Object.assign(new Error('User not found'), { statusCode: 404 });
  await _issueAndSendOtp(user, otpType);
  return { message: 'OTP resent successfully' };
}

// Email-based resend — handles both pending registrations and verified users
async function resendOtpByEmail(email, otpType = 'email_verification') {
  if (otpType === 'email_verification') {
    // Look in pending_registrations (user not yet created)
    const pending = await repo.findPendingByEmail(email);
    if (!pending) {
      // Check if a verified account exists for this email
      const user = await repo.findUserByEmail(email);
      if (user) {
        throw Object.assign(
          new Error('This email is already registered. Please log in.'),
          { statusCode: 409 },
        );
      }
      throw Object.assign(new Error('User not found'), { statusCode: 404 });
    }

    if (pending.resend_count >= MAX_OTP_RESENDS) {
      // The allowance is per rolling window. Nothing used to clear it, so the
      // promised wait never actually helped -- the user stayed blocked forever.
      const windowStart = new Date(pending.created_at).getTime();
      const elapsedMin = (Date.now() - windowStart) / 60000;

      if (elapsedMin < RESEND_COOLDOWN_MIN) {
        const waitMin = Math.max(1, Math.ceil(RESEND_COOLDOWN_MIN - elapsedMin));
        throw Object.assign(
          new Error(
            `No codes left for now. Please wait ${waitMin} minute(s) before requesting another.`,
          ),
          {
            statusCode: 429,
            details: {
              code: 'RESEND_LIMIT_REACHED',
              retryAfterMinutes: waitMin,
              maxSends: MAX_OTP_RESENDS + 1,
            },
          },
        );
      }
      await repo.resetPendingResendWindow(email);
    }

    const otpCode  = generateOtp();
    const expiresAt = otpExpiresAt();
    await repo.updatePendingOtp(email, otpCode, expiresAt);
    await sendOtpEmail(email, otpCode, pending.full_name);
    return { message: 'OTP resent successfully' };
  }

  // Password-reset and other types — look in users table
  const user = await repo.findUserByEmail(email);
  if (!user) throw Object.assign(new Error('User not found'), { statusCode: 404 });
  return resendOtp(user.id, otpType);
}

// ─── Login ────────────────────────────────────────────────────────────────────

async function login({ identifier, password, deviceInfo, ipAddress, deviceName, deviceId }) {
  // Accept email or phone
  const isEmail = identifier.includes('@');
  const user = isEmail
    ? await repo.findUserByEmail(identifier)
    : await repo.findUserByPhone(identifier);

  if (!user) {
    // A sign-up that never completed OTP lives in pending_registrations, not
    // users -- so a plain "invalid credentials" would strand the person with no
    // way back. Send the client to the OTP screen instead.
    const pending = isEmail
      ? await repo.findPendingByEmail(identifier)
      : await repo.findPendingByPhone(identifier);
    if (pending) {
      throw Object.assign(new Error('Account not verified. Please verify your email with the OTP sent.'), {
        statusCode: 403,
        details: { code: 'REGISTRATION_INCOMPLETE', email: pending.email },
      });
    }
    // Told apart from a wrong password so the app can offer "Create account".
    // This says the identifier is unused, which the pending-registration branch
    // above and the register endpoint's "already in use" already reveal.
    throw Object.assign(
      new Error(isEmail
        ? 'No account uses this email. Check it, or create an account.'
        : 'No account uses this phone number. Check it, or create an account.'),
      {
        statusCode: 404,
        details: { code: 'ACCOUNT_NOT_FOUND' },
      },
    );
  }
  if (!user.is_active) {
    throw Object.assign(new Error('Account is deactivated'), {
      statusCode: 403,
      details: { code: 'ACCOUNT_DEACTIVATED' },
    });
  }
  if (!user.is_verified) {
    // The client routes straight to the OTP screen on this code, so hand back
    // the email it needs to resume verification.
    throw Object.assign(new Error('Account not verified. Please verify your OTP.'), {
      statusCode: 403,
      details: { code: 'ACCOUNT_NOT_VERIFIED', email: user.email },
    });
  }

  if (user.is_locked) {
    const now = new Date();
    if (user.locked_until > now) {
      const mins = Math.ceil((user.locked_until - now) / 60000);
      throw Object.assign(
        new Error(`Account locked. Try again in ${mins} minute(s).`),
        {
          statusCode: 423,
          details: {
            code:              'ACCOUNT_LOCKED',
            lockedMinutes:     mins,
            lockedUntil:       new Date(user.locked_until).toISOString(),
            attemptsRemaining: 0,
          },
        },
      );
    }
    await repo.resetFailedAttempts(user.id);
  }

  const valid = await comparePassword(password, user.password_hash);
  if (!valid) {
    await repo.incrementFailedAttempts(user.id);
    const { rows } = await require('../../config/database').query(
      'SELECT failed_attempts FROM users WHERE id = $1',
      [user.id],
    );
    const attempts = rows[0].failed_attempts;

    if (attempts >= MAX_FAILED) {
      const lockUntil = new Date(Date.now() + LOCK_MINUTES * 60 * 1000);
      await repo.lockUser(user.id, lockUntil);
      throw Object.assign(
        new Error(`Too many failed attempts. Account locked for ${LOCK_MINUTES} minutes.`),
        {
          statusCode: 423,
          details: {
            code:               'ACCOUNT_LOCKED',
            lockedMinutes:      LOCK_MINUTES,
            lockedUntil:        lockUntil.toISOString(),
            attemptsRemaining:  0,
          },
        },
      );
    }

    throw Object.assign(
      new Error(`Invalid credentials. ${MAX_FAILED - attempts} attempt(s) remaining.`),
      {
        statusCode: 401,
        details: {
          code:              'INVALID_CREDENTIALS',
          attemptsRemaining: MAX_FAILED - attempts,
          maxAttempts:       MAX_FAILED,
        },
      },
    );
  }

  await repo.resetFailedAttempts(user.id);
  // Catches a worker record made for this phone after the account was created.
  await require('../workers/worker.service').linkWorkerAccount(user);

  const tokens = await startSession(user, { deviceName, deviceInfo, ipAddress, deviceId });

  return {
    user: {
      id:          user.id,
      full_name:   user.full_name,
      email:       user.email,
      role:        user.role,
      // The app reads the profile picture's id from here after a sign-in;
      // without it the picture only came back on the next cold start.
      photo_id:    user.photo_id || null,
      // The language they last chose, or null for the role's default — so a
      // worker on a new phone opens in the language they left in.
      lang:        user.lang || null,
      is_verified: user.is_verified,
      is_active:   user.is_active,
      created_at:  user.created_at,
    },
    accessToken:  tokens.accessToken,
    refreshToken: tokens.refreshToken,
  };
}

// ─── Token Refresh ────────────────────────────────────────────────────────────

async function refreshTokens(rawRefreshToken) {
  let decoded;
  try {
    decoded = verifyRefreshToken(rawRefreshToken);
  } catch {
    throw Object.assign(new Error('Invalid or expired refresh token'), { statusCode: 401 });
  }

  const tokenHash = hashToken(rawRefreshToken);
  const stored    = await repo.findRefreshToken(tokenHash);

  if (!stored || stored.is_revoked || new Date(stored.expires_at) < new Date()) {
    throw Object.assign(new Error('Refresh token revoked or expired'), { statusCode: 401 });
  }

  const user = await repo.findUserById(decoded.sub);
  if (!user || !user.is_active) {
    throw Object.assign(new Error('User not found or inactive'), { statusCode: 401 });
  }

  await repo.revokeRefreshToken(tokenHash);
  // Same sign-in, new token: the session and its details carry over, so the
  // phone stays one entry in "Security & devices".
  const sessionId = stored.session_id || stored.id;
  const tokens    = buildTokenPair(user, sessionId);
  await repo.storeRefreshToken({
    userId: user.id,
    tokenHash: hashToken(tokens.refreshToken),
    expiresAt: new Date(Date.now() + REFRESH_TTL_MS),
    sessionId,
    sessionStartedAt: stored.session_started_at,
    deviceInfo: stored.device_info,
    deviceName: stored.device_name,
    deviceId: stored.device_id,
    ipAddress: stored.ip_address,
    location: stored.location,
    locationSource: stored.location_source,
  });

  return tokens;
}

// ─── Logout ───────────────────────────────────────────────────────────────────

/**
 * Log out this phone — or, with `logoutAllDevices`, every phone. Either way
 * the phones logged out stop receiving push notifications, and their access
 * tokens stop working at once (see isSessionLive).
 */
async function logout(rawRefreshToken, logoutAllDevices = false, userId = null) {
  if (logoutAllDevices && userId) {
    const sessions = await repo.liveSessionIds(userId);
    await repo.revokeAllUserTokens(userId);
    await notificationsService().removeDevicesForUser(userId);
    forgetSessions(sessions);
  } else if (rawRefreshToken) {
    const stored = await repo.findRefreshToken(hashToken(rawRefreshToken));
    await repo.revokeRefreshToken(hashToken(rawRefreshToken));
    if (stored?.session_id) {
      await repo.revokeSession(stored.user_id, stored.session_id);
      await notificationsService().removeDevicesForSessions([stored.session_id]);
      forgetSessions([stored.session_id]);
    }
  }
  return { message: 'Logged out successfully' };
}

// ─── Sessions: signed-in devices ──────────────────────────────────────────────

const REFRESH_TTL_MS = 7 * 24 * 60 * 60 * 1000;

// Required lazily: the notification module reads this module's users.
const notificationsService = () => require('../notifications/notification.service');

/**
 * Open a session for a sign-in on one phone and issue its tokens.
 *
 * The phone sends its model as `deviceName`. Its approximate location starts
 * as a guess from the public IP, looked up in the background so the sign-in
 * never waits on it; the phone replaces it with a GPS city when it can.
 *
 * The app also sends `deviceId`, a random id made once per install. Signing in
 * again on the same phone then replaces the account's older sessions on it —
 * same id, or same model name (a reinstall makes a new id) — so the phone is
 * listed once however often it signs in. Without an id (the web panel, older
 * app builds) every sign-in is its own session, as before.
 */
async function startSession(user, {
  deviceName = null, deviceInfo = null, ipAddress = null, deviceId = null,
} = {}) {
  const id = cleanDeviceId(deviceId);
  if (id) {
    const name = cleanDeviceName(deviceName);
    const replaced = await repo.revokeSessionsOnDevice(
      user.id, id, name && !GENERIC_DEVICE_NAMES.has(name) ? name : null,
    );
    if (replaced.length) {
      await notificationsService().removeDevicesForSessions(replaced);
      forgetSessions(replaced);
    }
  }
  const sessionId = crypto.randomUUID();
  const tokens = buildTokenPair(user, sessionId);
  await repo.storeRefreshToken({
    userId: user.id,
    tokenHash: hashToken(tokens.refreshToken),
    expiresAt: new Date(Date.now() + REFRESH_TTL_MS),
    sessionId,
    deviceInfo,
    deviceName: cleanDeviceName(deviceName) || deviceFromUserAgent(deviceInfo),
    deviceId: id,
    ipAddress,
  });

  if (ipLocation.isPublicIp(ipAddress)) {
    ipLocation.locate(ipAddress)
      .then((place) => place && repo.setSessionLocation(sessionId, place, 'ip'))
      .catch(() => {});
  }
  return tokens;
}

/** The app's fallbacks when it cannot read the model: too common to mean one phone. */
const GENERIC_DEVICE_NAMES = new Set(['Android phone', 'iPhone', 'Browser', 'Cropsify app', 'Unknown device']);

function cleanDeviceId(id) {
  return typeof id === 'string' && /^[A-Za-z0-9_-]{16,64}$/.test(id) ? id : null;
}

function cleanDeviceName(name) {
  return (typeof name === 'string' ? name.trim().slice(0, 120) : '') || null;
}

/** A readable name when the client did not send one. */
function deviceFromUserAgent(ua) {
  const s = String(ua || '');
  if (/android/i.test(s)) return 'Android phone';
  if (/iphone|ios/i.test(s)) return 'iPhone';
  if (/dart/i.test(s)) return 'Cropsify app';
  return s ? 'Unknown device' : null;
}

/**
 * Whether a session is still signed in. Asked on every authenticated request,
 * so answers are kept for 15 seconds; logging a session out drops its entry at
 * once, so the logged-out phone is refused on its very next request.
 */
const liveCache = new Map();
const LIVE_CACHE_MS = 15 * 1000;

async function isSessionLive(sessionId) {
  const hit = liveCache.get(sessionId);
  if (hit && Date.now() - hit.at < LIVE_CACHE_MS) return hit.live;
  const live = await repo.isSessionLive(sessionId);
  liveCache.set(sessionId, { live, at: Date.now() });
  if (liveCache.size > 5000) liveCache.delete(liveCache.keys().next().value);
  return live;
}

function forgetSessions(sessionIds) {
  for (const id of sessionIds) liveCache.delete(id);
}

/** The user's signed-in devices for "Security & devices", this one first. */
async function listSessions(userId, currentSessionId) {
  const rows = await repo.listSessions(userId);
  const sessions = rows.map((r) => ({
    id: r.session_id,
    deviceName: r.device_name || deviceFromUserAgent(r.device_info) || 'Unknown device',
    location: r.location,
    startedAt: r.session_started_at,
    lastActiveAt: r.last_active_at,
    current: r.session_id === currentSessionId,
  }));
  return sessions.sort((a, b) => Number(b.current) - Number(a.current));
}

/** Log out one device. 404 when it is not this user's (or already logged out). */
async function logoutSession(userId, sessionId) {
  if (!await repo.revokeSession(userId, sessionId)) {
    throw Object.assign(new Error('Device not found'), { statusCode: 404 });
  }
  await notificationsService().removeDevicesForSessions([sessionId]);
  forgetSessions([sessionId]);
}

/** "Log out all other devices": every session except the one making the request. */
async function logoutOtherSessions(userId, currentSessionId) {
  if (!currentSessionId) {
    throw Object.assign(new Error('Sign in again on this phone to manage your devices'),
      { statusCode: 409 });
  }
  const sessions = await repo.revokeOtherSessions(userId, currentSessionId);
  await notificationsService().removeDevicesForSessions(sessions);
  forgetSessions(sessions);
  return sessions.length;
}

/** The phone's GPS-named city for its own session — replaces any IP guess. */
async function reportSessionLocation(sessionId, location) {
  if (!sessionId) return;
  const place = String(location || '').trim().slice(0, 160);
  if (place) await repo.setSessionLocation(sessionId, place, 'gps');
}


// ─── Forgot Password ──────────────────────────────────────────────────────────

/**
 * The account a reset is for, or a clear refusal. "Forgot password" says when
 * no account uses the email, so a typo is caught here instead of the person
 * waiting for a link that will never come. Sign-in (ACCOUNT_NOT_FOUND) and
 * sign-up ("already in use") already reveal whether an email is registered,
 * and /auth is rate-limited (authLimiter).
 */
async function accountForReset(email) {
  const user = await repo.findUserByEmail(email);
  if (!user) {
    throw Object.assign(new Error('No account uses this email. Check it, or create an account.'), {
      statusCode: 404,
      details: { code: 'ACCOUNT_NOT_FOUND' },
    });
  }
  if (!user.is_active) {
    throw Object.assign(new Error('This account is deactivated. Contact support to restore it.'), {
      statusCode: 403,
      details: { code: 'ACCOUNT_DEACTIVATED' },
    });
  }
  return user;
}

async function forgotPassword(email, { keepSessionId = null } = {}) {
  const user = await accountForReset(email);

  const rawToken  = crypto.randomBytes(32).toString('hex');
  const tokenHash = crypto.createHash('sha256').update(rawToken).digest('hex');
  const expiresAt = new Date(Date.now() + RESET_EXPIRES_MINUTES * 60 * 1000);

  await repo.createPasswordReset({ userId: user.id, tokenHash, expiresAt, keepSessionId });

  const resetLink = `${process.env.FRONTEND_URL || 'http://localhost:3000'}/reset-password?token=${rawToken}`;

  // Fire-and-forget — email failure must not block the API response
  sendPasswordResetEmail(user.email, resetLink).catch((err) => {
    console.error('[forgotPassword] email send failed:', err.message);
  });

  return { message: `A reset link was sent to ${user.email}.` };
}

/**
 * "Forgot password?" from the change-password screen: the same link, sent to
 * the account's own address, but the phone that asked stays signed in when the
 * reset is used — so the user can come back and carry on. Others are signed out.
 */
async function forgotPasswordSignedIn(userId, sessionId) {
  const user = await repo.findUserById(userId);
  if (!user) throw Object.assign(new Error('User not found'), { statusCode: 404 });
  await forgotPassword(user.email, { keepSessionId: sessionId || null });
  return { email: user.email, message: `A reset link was sent to ${user.email}` };
}

// ─── OTP-based Password Reset ─────────────────────────────────────────────────

async function forgotPasswordOtp(email) {
  const user = await accountForReset(email);

  const code = generateOtp();
  // A reset code has to survive "go read your email and come back", so it uses
  // the password-reset window rather than the 3-minute sign-up OTP window.
  const expiresAt = otpExpiresAt(RESET_EXPIRES_MINUTES);
  await repo.createOtp({ userId: user.id, otpCode: code, otpType: 'password_reset', expiresAt });

  sendPasswordResetOtpEmail(user.email, code).catch((err) => {
    console.error('[forgotPasswordOtp] email failed:', err.message);
  });

  return { message: 'A 6-digit reset code has been sent to your email.' };
}

async function resetPasswordWithOtp(email, otp, newPassword) {
  const user = await repo.findUserByEmail(email);
  if (!user) throw Object.assign(new Error('User not found'), { statusCode: 404 });

  const record = await repo.findValidOtp(user.id, 'password_reset');
  if (!record) throw Object.assign(new Error('Reset code expired or not found'), { statusCode: 400 });

  if (record.attempts >= MAX_OTP_ATTEMPTS) {
    await repo.markOtpUsed(record.id);
    throw Object.assign(
      new Error('Too many incorrect attempts. Please request a new code.'),
      { statusCode: 429, details: { code: 'OTP_ATTEMPTS_EXCEEDED' } },
    );
  }

  if (record.otp_code !== otp) {
    await repo.incrementOtpAttempts(record.id);
    throw Object.assign(new Error('Invalid reset code'), {
      statusCode: 400,
      details: {
        code: 'INVALID_OTP',
        attemptsRemaining: Math.max(0, MAX_OTP_ATTEMPTS - (record.attempts + 1)),
      },
    });
  }

  await repo.markOtpUsed(record.id);
  const passwordHash = await hashPassword(newPassword);
  await repo.updatePassword(user.id, passwordHash);
  await repo.revokeAllUserTokens(user.id);

  return { message: 'Password reset successfully. Please log in.' };
}

// ─── Reset Password ───────────────────────────────────────────────────────────

async function resetPassword(rawToken, newPassword) {
  const tokenHash = crypto.createHash('sha256').update(rawToken).digest('hex');
  const record    = await repo.findValidPasswordReset(tokenHash);

  if (!record) throw Object.assign(new Error('Reset link is invalid or expired'), { statusCode: 400 });

  const passwordHash = await hashPassword(newPassword);
  await repo.updatePassword(record.user_id, passwordHash);
  await repo.markPasswordResetUsed(record.id);
  if (record.keep_session_id) {
    // Asked for from a signed-in phone: that one stays, every other device goes.
    const sessions = await repo.revokeOtherSessions(record.user_id, record.keep_session_id);
    await notificationsService().removeDevicesForSessions(sessions);
    forgetSessions(sessions);
  } else {
    await repo.revokeAllUserTokens(record.user_id);
  }

  return { message: 'Password reset successfully. Please log in.' };
}

// ─── Private helpers ──────────────────────────────────────────────────────────

async function _issueAndSendOtp(user, otpType) {
  const code      = generateOtp();
  const expiresAt = otpExpiresAt();
  await repo.createOtp({ userId: user.id, otpCode: code, otpType, expiresAt });

  // Await email so the API only responds after the email is confirmed sent.
  // If it fails, log and continue — OTP is in the DB and user can resend.
  try {
    await sendOtpEmail(user.email, code);
  } catch (err) {
    console.error('[_issueAndSendOtp] email send failed:', err.message);
  }
}

module.exports = {
  isSessionLive,
  listSessions,
  logoutSession,
  logoutOtherSessions,
  reportSessionLocation,
  register,
  forgotPasswordSignedIn,
  verifyOtp,
  verifyOtpByEmail,
  resendOtp,
  resendOtpByEmail,
  login,
  refreshTokens,
  logout,
  forgotPassword,
  resetPassword,
  forgotPasswordOtp,
  resetPasswordWithOtp,
};