const { query, transaction } = require('../../config/database');
const { encrypt, cnicHash, withPlainCnic } = require('../../utils/pii.utils');

// ─── Users ────────────────────────────────────────────────────────────────────

async function createUser({ fullName, email, phone, cnic, passwordHash, role }) {
  const { rows } = await query(
    `INSERT INTO users (full_name, email, phone, cnic, cnic_hash, password_hash, role)
     VALUES ($1, $2, $3, $4, $5, $6, $7)
     RETURNING id, full_name, email, phone, cnic, role, is_verified, created_at`,
    [fullName, email, phone, encrypt(cnic), cnicHash(cnic), passwordHash, role],
  );
  return withPlainCnic(rows[0]);
}

async function findUserByEmail(email) {
  const { rows } = await query(
    `SELECT id, full_name, email, phone, cnic, password_hash, role, photo_id, lang,
            is_verified, is_active, is_locked, locked_until,
            failed_attempts, created_at
     FROM users WHERE LOWER(email) = LOWER($1)`,
    [email],
  );
  return withPlainCnic(rows[0]) || null;
}

async function findUserByCnic(cnic) {
  const { rows } = await query(
    `SELECT id FROM users WHERE cnic_hash = $1`,
    [cnicHash(cnic)],
  );
  return rows[0] || null;
}

async function findUserByPhone(phone) {
  const { rows } = await query(
    `SELECT id, full_name, email, phone, cnic, password_hash, role, photo_id, lang,
            is_verified, is_active, is_locked, locked_until,
            failed_attempts, created_at
     FROM users WHERE phone = $1`,
    [phone],
  );
  return withPlainCnic(rows[0]) || null;
}

async function findUserById(id) {
  const { rows } = await query(
    `SELECT id, full_name, email, phone, cnic, role,
            is_verified, is_active, created_at
     FROM users WHERE id = $1`,
    [id],
  );
  return withPlainCnic(rows[0]) || null;
}

async function markUserVerified(userId) {
  await query(
    `UPDATE users SET is_verified = TRUE, updated_at = NOW() WHERE id = $1`,
    [userId],
  );
}

async function incrementFailedAttempts(userId) {
  await query(
    `UPDATE users SET failed_attempts = failed_attempts + 1, updated_at = NOW()
     WHERE id = $1`,
    [userId],
  );
}

async function lockUser(userId, lockUntil) {
  await query(
    `UPDATE users SET is_locked = TRUE, locked_until = $2, updated_at = NOW()
     WHERE id = $1`,
    [userId, lockUntil],
  );
}

async function resetFailedAttempts(userId) {
  await query(
    `UPDATE users
     SET failed_attempts = 0, is_locked = FALSE, locked_until = NULL, updated_at = NOW()
     WHERE id = $1`,
    [userId],
  );
}

async function updatePassword(userId, passwordHash) {
  await query(
    `UPDATE users SET password_hash = $2, updated_at = NOW() WHERE id = $1`,
    [userId, passwordHash],
  );
}

async function deactivateUser(userId) {
  await query(
    `UPDATE users SET is_active = FALSE, updated_at = NOW() WHERE id = $1`,
    [userId],
  );
}

// ─── Pending Registrations ────────────────────────────────────────────────────
// User data lives here until OTP is verified; then it moves to the users table.

async function upsertPendingRegistration({ fullName, email, phone, cnic, passwordHash, role, otpCode, otpExpiresAt }) {
  const { rows } = await query(
    `INSERT INTO pending_registrations
       (email, phone, cnic, cnic_hash, full_name, password_hash, role, otp_code, otp_expires_at, resend_count)
     VALUES ($1, $2, $3, $9, $4, $5, $6, $7, $8, 0)
     ON CONFLICT (email) DO UPDATE
       SET phone         = EXCLUDED.phone,
           cnic          = EXCLUDED.cnic,
           cnic_hash     = EXCLUDED.cnic_hash,
           full_name     = EXCLUDED.full_name,
           password_hash = EXCLUDED.password_hash,
           role          = EXCLUDED.role,
           otp_code      = EXCLUDED.otp_code,
           otp_expires_at = EXCLUDED.otp_expires_at,
           resend_count  = 0,
           -- A new code must come with a fresh set of guesses. Without this the
           -- old attempt count carries over and the first wrong guess against a
           -- brand-new code can burn it immediately.
           attempts      = 0,
           created_at    = NOW()
     RETURNING *`,
    [email, phone, encrypt(cnic), fullName, passwordHash, role, otpCode, otpExpiresAt, cnicHash(cnic)],
  );
  return withPlainCnic(rows[0]);
}

async function findPendingByEmail(email) {
  const { rows } = await query(
    `SELECT * FROM pending_registrations WHERE LOWER(email) = LOWER($1)`,
    [email],
  );
  return withPlainCnic(rows[0]) || null;
}

async function findPendingByPhone(phone) {
  const { rows } = await query(
    `SELECT id, email FROM pending_registrations WHERE phone = $1`,
    [phone],
  );
  return rows[0] || null;
}

async function findPendingByCnic(cnic) {
  const { rows } = await query(
    `SELECT id, email FROM pending_registrations WHERE cnic_hash = $1`,
    [cnicHash(cnic)],
  );
  return rows[0] || null;
}

async function updatePendingOtp(email, otpCode, otpExpiresAt) {
  await query(
    `UPDATE pending_registrations
     SET otp_code = $2, otp_expires_at = $3,
         resend_count = resend_count + 1, attempts = 0
     WHERE email = $1`,
    [email, otpCode, otpExpiresAt],
  );
}

/// Starts a fresh resend allowance. created_at doubles as the window start.
async function resetPendingResendWindow(email) {
  await query(
    `UPDATE pending_registrations SET resend_count = 0, created_at = NOW()
     WHERE LOWER(email) = LOWER($1)`,
    [email],
  );
}

async function expirePendingOtp(email) {
  await query(
    `UPDATE pending_registrations SET otp_expires_at = NOW()
     WHERE LOWER(email) = LOWER($1)`,
    [email],
  );
}

async function incrementPendingAttempts(email) {
  const { rows } = await query(
    `UPDATE pending_registrations SET attempts = attempts + 1
     WHERE LOWER(email) = LOWER($1)
     RETURNING attempts`,
    [email],
  );
  return rows[0]?.attempts ?? 0;
}

async function deletePendingByEmail(email) {
  await query(`DELETE FROM pending_registrations WHERE email = $1`, [email]);
}

// ─── OTPs ─────────────────────────────────────────────────────────────────────

async function createOtp({ userId, otpCode, otpType, expiresAt }) {
  // Invalidate existing unused OTPs of the same type
  await query(
    `UPDATE otps SET is_used = TRUE WHERE user_id = $1 AND otp_type = $2 AND is_used = FALSE`,
    [userId, otpType],
  );

  const { rows } = await query(
    `INSERT INTO otps (user_id, otp_code, otp_type, expires_at)
     VALUES ($1, $2, $3, $4)
     RETURNING id, otp_code, expires_at`,
    [userId, otpCode, otpType, expiresAt],
  );
  return rows[0];
}

async function findValidOtp(userId, otpType) {
  const { rows } = await query(
    `SELECT id, otp_code, expires_at, attempts
     FROM otps
     WHERE user_id = $1
       AND otp_type = $2
       AND is_used = FALSE
       AND expires_at > NOW()
     ORDER BY created_at DESC
     LIMIT 1`,
    [userId, otpType],
  );
  return rows[0] || null;
}

async function markOtpUsed(otpId) {
  await query(`UPDATE otps SET is_used = TRUE WHERE id = $1`, [otpId]);
}

async function incrementOtpAttempts(otpId) {
  await query(`UPDATE otps SET attempts = attempts + 1 WHERE id = $1`, [otpId]);
}

async function countOtpResends(userId, otpType) {
  const { rows } = await query(
    `SELECT COUNT(*) AS cnt
     FROM otps
     WHERE user_id = $1 AND otp_type = $2 AND created_at > NOW() - INTERVAL '30 minutes'`,
    [userId, otpType],
  );
  return parseInt(rows[0].cnt);
}

// ─── Refresh Tokens ───────────────────────────────────────────────────────────

/**
 * One row per refresh token. `session_id` and the session's details travel
 * from row to row as the token rotates, so one sign-in stays one session.
 */
async function storeRefreshToken({
  userId, tokenHash, deviceInfo = null, ipAddress = null, expiresAt,
  sessionId, sessionStartedAt = null, deviceName = null, location = null, locationSource = null,
  deviceId = null,
}) {
  await query(
    `INSERT INTO refresh_tokens
       (user_id, token_hash, device_info, ip_address, expires_at,
        session_id, session_started_at, last_used_at, device_name, location, location_source, device_id)
     VALUES ($1, $2, $3, $4, $5, $6, COALESCE($7, NOW()), NOW(), $8, $9, $10, $11)`,
    [userId, tokenHash, deviceInfo, ipAddress, expiresAt,
     sessionId, sessionStartedAt, deviceName, location, locationSource, deviceId],
  );
}

async function findRefreshToken(tokenHash) {
  const { rows } = await query(
    `SELECT id, user_id, expires_at, is_revoked, session_id, session_started_at,
            device_info, device_name, ip_address, location, location_source, device_id
     FROM refresh_tokens
     WHERE token_hash = $1`,
    [tokenHash],
  );
  return rows[0] || null;
}

// ─── Sessions (Security & devices) ────────────────────────────────────────────

/**
 * The user's signed-in devices: one row per session that still has a live
 * refresh token, newest activity first.
 */
async function listSessions(userId) {
  const { rows } = await query(
    `SELECT * FROM (
       SELECT DISTINCT ON (session_id)
              session_id, device_name, device_info, ip_address, location, location_source,
              session_started_at, COALESCE(last_used_at, created_at) AS last_active_at
       FROM refresh_tokens
       WHERE user_id = $1 AND NOT is_revoked AND expires_at > NOW()
       ORDER BY session_id, created_at DESC
     ) s
     ORDER BY last_active_at DESC`,
    [userId],
  );
  return rows;
}

/** Is this sign-in still on — not logged out, not expired? */
async function isSessionLive(sessionId) {
  const { rows } = await query(
    `SELECT 1 FROM refresh_tokens
     WHERE session_id = $1 AND NOT is_revoked AND expires_at > NOW() LIMIT 1`,
    [sessionId],
  );
  return rows.length > 0;
}

/** Log out one device. Returns false when it is not this user's, or already out. */
async function revokeSession(userId, sessionId) {
  const { rowCount } = await query(
    `UPDATE refresh_tokens SET is_revoked = TRUE
     WHERE user_id = $1 AND session_id = $2 AND NOT is_revoked`,
    [userId, sessionId],
  );
  return rowCount > 0;
}

/**
 * End this account's earlier sessions on one phone, before it signs in again:
 * those with the same install id, and, when a model name is given, those with
 * that name (a reinstall makes a new id, and rows from before ids have none).
 * Returns the sessions ended.
 */
async function revokeSessionsOnDevice(userId, deviceId, deviceName = null) {
  const { rows } = await query(
    `UPDATE refresh_tokens SET is_revoked = TRUE
     WHERE user_id = $1 AND NOT is_revoked
       AND (device_id = $2 OR ($3::text IS NOT NULL AND device_name = $3))
     RETURNING session_id`,
    [userId, deviceId, deviceName],
  );
  return [...new Set(rows.map((r) => r.session_id))];
}

/** Log out every device but one. Returns the sessions that were logged out. */
async function revokeOtherSessions(userId, keepSessionId) {
  const { rows } = await query(
    `UPDATE refresh_tokens SET is_revoked = TRUE
     WHERE user_id = $1 AND session_id IS DISTINCT FROM $2 AND NOT is_revoked
     RETURNING session_id`,
    [userId, keepSessionId],
  );
  return [...new Set(rows.map((r) => r.session_id))];
}

/** All of a user's sessions, for "log out everywhere". */
async function liveSessionIds(userId) {
  const { rows } = await query(
    `SELECT DISTINCT session_id FROM refresh_tokens WHERE user_id = $1 AND NOT is_revoked`,
    [userId],
  );
  return rows.map((r) => r.session_id);
}

/**
 * Where a session is. A GPS city from the phone replaces an IP guess; an IP
 * guess never replaces a GPS city.
 */
async function setSessionLocation(sessionId, location, source) {
  await query(
    `UPDATE refresh_tokens SET location = $2, location_source = $3, last_used_at = NOW()
     WHERE session_id = $1 AND NOT is_revoked
       AND ($3 = 'gps' OR location_source IS DISTINCT FROM 'gps')`,
    [sessionId, location, source],
  );
}

async function revokeRefreshToken(tokenHash) {
  await query(
    `UPDATE refresh_tokens SET is_revoked = TRUE WHERE token_hash = $1`,
    [tokenHash],
  );
}

async function revokeAllUserTokens(userId) {
  await query(
    `UPDATE refresh_tokens SET is_revoked = TRUE WHERE user_id = $1`,
    [userId],
  );
}

// ─── Password Reset ───────────────────────────────────────────────────────────

async function createPasswordReset({ userId, tokenHash, expiresAt, keepSessionId = null }) {
  // Invalidate previous resets
  await query(
    `UPDATE password_resets SET is_used = TRUE WHERE user_id = $1 AND is_used = FALSE`,
    [userId],
  );
  await query(
    `INSERT INTO password_resets (user_id, token_hash, expires_at, keep_session_id) VALUES ($1, $2, $3, $4)`,
    [userId, tokenHash, expiresAt, keepSessionId],
  );
}

async function findValidPasswordReset(tokenHash) {
  const { rows } = await query(
    `SELECT id, user_id, expires_at, keep_session_id
     FROM password_resets
     WHERE token_hash = $1 AND is_used = FALSE AND expires_at > NOW()`,
    [tokenHash],
  );
  return rows[0] || null;
}

async function markPasswordResetUsed(id) {
  await query(`UPDATE password_resets SET is_used = TRUE WHERE id = $1`, [id]);
}

module.exports = {
  listSessions,
  isSessionLive,
  revokeSession,
  revokeOtherSessions,
  revokeSessionsOnDevice,
  liveSessionIds,
  setSessionLocation,
  upsertPendingRegistration,
  findPendingByEmail,
  findPendingByPhone,
  findPendingByCnic,
  updatePendingOtp,
  incrementPendingAttempts,
  expirePendingOtp,
  resetPendingResendWindow,
  deletePendingByEmail,
  createUser,
  findUserByEmail,
  findUserByPhone,
  findUserByCnic,
  findUserById,
  markUserVerified,
  incrementFailedAttempts,
  lockUser,
  resetFailedAttempts,
  updatePassword,
  deactivateUser,
  createOtp,
  findValidOtp,
  markOtpUsed,
  incrementOtpAttempts,
  countOtpResends,
  storeRefreshToken,
  findRefreshToken,
  revokeRefreshToken,
  revokeAllUserTokens,
  createPasswordReset,
  findValidPasswordReset,
  markPasswordResetUsed,
};