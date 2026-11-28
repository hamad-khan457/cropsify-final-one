const { query, transaction } = require('../../config/database');
const { withPlainCnic } = require('../../utils/pii.utils');

// ─── Profile ──────────────────────────────────────────────────────────────────

/** What the app is handed after any change to the account itself. */
const PROFILE_COLUMNS = `id, full_name, email, phone, cnic, role, qualification, photo_id, lang,
                         is_verified, is_active, created_at`;

async function getProfile(userId) {
  const { rows } = await query(
    `SELECT u.id, u.full_name, u.email, u.phone, u.cnic, u.role,
            u.qualification, u.photo_id, u.lang,
            u.is_verified, u.is_active, u.created_at,
            np.push_alerts, np.email_digest, np.sms_alerts,
            np.quiet_hours_start, np.quiet_hours_end
     FROM users u
     LEFT JOIN notification_preferences np ON np.user_id = u.id
     WHERE u.id = $1`,
    [userId],
  );
  return withPlainCnic(rows[0]) || null;
}

/**
 * Name, phone and language are kept when absent or empty. Qualification can be
 * cleared, so "not sent" (keep) and "sent empty" (clear) are told apart by $4.
 */
async function updateProfile(userId, { fullName, phone, qualification, lang }) {
  const { rows } = await query(
    `UPDATE users
     SET full_name = COALESCE($2, full_name),
         phone     = COALESCE($3, phone),
         qualification = CASE WHEN $4 THEN $5 ELSE qualification END,
         lang      = COALESCE($6, lang),
         updated_at = NOW()
     WHERE id = $1
     RETURNING ${PROFILE_COLUMNS}`,
    [userId, fullName || null, phone || null, qualification !== undefined, qualification || null,
      lang || null],
  );
  return withPlainCnic(rows[0]);
}

/** The hash and the bits of the account a password-checked change needs. */
async function findCredentials(userId) {
  const { rows } = await query(
    'SELECT id, full_name, email, password_hash FROM users WHERE id = $1',
    [userId],
  );
  return rows[0] || null;
}

/** Point the account at a new picture (or none); hands back the one it replaced. */
async function setPhoto(userId, photoId) {
  const { rows } = await query(
    `WITH previous AS (SELECT photo_id FROM users WHERE id = $1)
     UPDATE users SET photo_id = $2, updated_at = NOW()
     WHERE id = $1
     RETURNING ${PROFILE_COLUMNS}, (SELECT photo_id FROM previous) AS previous_photo_id`,
    [userId, photoId],
  );
  return withPlainCnic(rows[0]) || null;
}

/** True while the attachment is the current picture of an active account. */
async function isProfilePhotoInUse(attachmentId) {
  const { rows } = await query(
    'SELECT 1 FROM users WHERE photo_id = $1 AND is_active',
    [attachmentId],
  );
  return rows.length > 0;
}

// ─── Email change ─────────────────────────────────────────────────────────────

/** Case-insensitive, like sign-in: "Ali@x.pk" and "ali@x.pk" are one inbox. */
async function emailTakenByOther(email, userId) {
  const { rows } = await query(
    'SELECT 1 FROM users WHERE LOWER(email) = LOWER($1) AND id <> $2',
    [email, userId],
  );
  return rows.length > 0;
}

/** Asking again replaces the pending address, its code and its attempt count. */
async function upsertEmailChange(userId, { newEmail, otpCode, expiresAt }) {
  await query(
    `INSERT INTO email_change_requests (user_id, new_email, otp_code, expires_at)
     VALUES ($1, $2, $3, $4)
     ON CONFLICT (user_id) DO UPDATE SET
       new_email  = EXCLUDED.new_email,
       otp_code   = EXCLUDED.otp_code,
       expires_at = EXCLUDED.expires_at,
       attempts   = 0,
       created_at = NOW()`,
    [userId, newEmail, otpCode, expiresAt],
  );
}

async function findEmailChange(userId) {
  const { rows } = await query(
    `SELECT user_id, new_email, otp_code, attempts, expires_at, expires_at < NOW() AS expired
     FROM email_change_requests WHERE user_id = $1`,
    [userId],
  );
  return rows[0] || null;
}

async function incrementEmailChangeAttempts(userId) {
  const { rows } = await query(
    `UPDATE email_change_requests SET attempts = attempts + 1
     WHERE user_id = $1 RETURNING attempts`,
    [userId],
  );
  return rows[0] ? rows[0].attempts : 0;
}

async function deleteEmailChange(userId) {
  await query('DELETE FROM email_change_requests WHERE user_id = $1', [userId]);
}

/**
 * Move the account to the confirmed address, in one transaction with clearing
 * the request. A half-finished sign-up waiting on the same address is dropped:
 * this user has just proved the inbox is theirs, and that sign-up could never
 * complete against the unique email anyway.
 */
async function applyEmailChange(userId, newEmail) {
  return transaction(async (client) => {
    const { rows } = await client.query(
      `UPDATE users SET email = $2, updated_at = NOW()
       WHERE id = $1
       RETURNING ${PROFILE_COLUMNS}`,
      [userId, newEmail],
    );
    await client.query('DELETE FROM email_change_requests WHERE user_id = $1', [userId]);
    await client.query('DELETE FROM pending_registrations WHERE LOWER(email) = LOWER($1)', [newEmail]);
    return withPlainCnic(rows[0]) || null;
  });
}

async function deactivateUser(userId) {
  await query(
    `UPDATE users SET is_active = FALSE, updated_at = NOW() WHERE id = $1`,
    [userId],
  );
}

async function exportUserData(userId) {
  const { rows } = await query(
    `SELECT u.id, u.full_name, u.email, u.phone, u.cnic, u.role, u.created_at,
            np.push_alerts, np.email_digest, np.sms_alerts
     FROM users u
     LEFT JOIN notification_preferences np ON np.user_id = u.id
     WHERE u.id = $1`,
    [userId],
  );
  return withPlainCnic(rows[0]) || null;
}

// ─── Notification Preferences ─────────────────────────────────────────────────

async function upsertNotificationPrefs(userId, { pushAlerts, emailDigest, smsAlerts, quietHoursStart, quietHoursEnd }) {
  const { rows } = await query(
    `INSERT INTO notification_preferences
       (user_id, push_alerts, email_digest, sms_alerts, quiet_hours_start, quiet_hours_end)
     VALUES ($1, $2, $3, $4, $5, $6)
     ON CONFLICT (user_id) DO UPDATE SET
       push_alerts        = EXCLUDED.push_alerts,
       email_digest       = EXCLUDED.email_digest,
       sms_alerts         = EXCLUDED.sms_alerts,
       quiet_hours_start  = EXCLUDED.quiet_hours_start,
       quiet_hours_end    = EXCLUDED.quiet_hours_end,
       updated_at         = NOW()
     RETURNING *`,
    [userId, pushAlerts, emailDigest, smsAlerts, quietHoursStart || null, quietHoursEnd || null],
  );
  return rows[0];
}

async function getNotificationPrefs(userId) {
  const { rows } = await query(
    `SELECT * FROM notification_preferences WHERE user_id = $1`,
    [userId],
  );
  return rows[0] || null;
}

module.exports = {
  getProfile,
  updateProfile,
  findCredentials,
  setPhoto,
  isProfilePhotoInUse,
  emailTakenByOther,
  upsertEmailChange,
  findEmailChange,
  incrementEmailChangeAttempts,
  deleteEmailChange,
  applyEmailChange,
  deactivateUser,
  exportUserData,
  upsertNotificationPrefs,
  getNotificationPrefs,
};