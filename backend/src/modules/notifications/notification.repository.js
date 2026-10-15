const { query } = require('../../config/database');

// `body` is included: the feed renders it inline, so a second fetch per row would
// be wasted. `delivered_push` is internal and never leaves the server.
const NOTIFICATION_COLUMNS = `id, user_id, type, title, body, entity_type, entity_id,
       is_read, read_at, created_at`;

async function insert({ userId, type, title, body, entityType, entityId }) {
  const { rows } = await query(
    `INSERT INTO notifications (user_id, type, title, body, entity_type, entity_id)
     VALUES ($1,$2,$3,$4,$5,$6)
     RETURNING ${NOTIFICATION_COLUMNS}`,
    [userId, type, title, body ?? null, entityType ?? null, entityId ?? null],
  );
  return rows[0];
}

/**
 * One page of a user's feed, newest first. `unreadOnly` narrows it to the badge set.
 */
async function findByUser(userId, { unreadOnly = false, limit = 20, offset = 0 } = {}) {
  const { rows } = await query(
    `SELECT ${NOTIFICATION_COLUMNS}
     FROM notifications
     WHERE user_id = $1 ${unreadOnly ? 'AND is_read = FALSE' : ''}
     ORDER BY created_at DESC, id DESC
     LIMIT $2 OFFSET $3`,
    [userId, limit, offset],
  );
  return rows;
}

async function countUnread(userId) {
  const { rows } = await query(
    'SELECT COUNT(*)::int AS count FROM notifications WHERE user_id = $1 AND is_read = FALSE',
    [userId],
  );
  return rows[0].count;
}

/**
 * Scoped by user_id as well as id: a notification belonging to someone else must
 * come back as "not found", never as a silent success.
 */
async function markRead(id, userId) {
  const { rows } = await query(
    `UPDATE notifications
     SET is_read = TRUE, read_at = COALESCE(read_at, NOW())
     WHERE id = $1 AND user_id = $2
     RETURNING ${NOTIFICATION_COLUMNS}`,
    [id, userId],
  );
  return rows[0] || null;
}

async function markAllRead(userId) {
  const { rows } = await query(
    `UPDATE notifications
     SET is_read = TRUE, read_at = COALESCE(read_at, NOW())
     WHERE user_id = $1 AND is_read = FALSE
     RETURNING id`,
    [userId],
  );
  return rows.length;
}

// ---------------------------------------------------------------------------
// Devices — where push notifications go
// ---------------------------------------------------------------------------

/**
 * Record a phone's push token for this user. The token identifies the app
 * install, so if another account already had it (someone else signed in on this
 * phone before), it moves to the caller.
 */
async function upsertDevice({ token, userId, platform, sessionId = null }) {
  const { rows } = await query(
    `INSERT INTO device_tokens (token, user_id, platform, session_id)
     VALUES ($1, $2, $3, $4)
     ON CONFLICT (token) DO UPDATE
       SET user_id = EXCLUDED.user_id, platform = EXCLUDED.platform,
           session_id = EXCLUDED.session_id, last_seen_at = NOW()
     RETURNING token, user_id, platform, session_id, created_at, last_seen_at`,
    [token, userId, platform, sessionId],
  );
  return rows[0];
}

/** Phones logged out from "Security & devices" stop receiving notifications. */
async function removeDevicesForSessions(sessionIds) {
  if (!sessionIds.length) return 0;
  const { rowCount } = await query(
    'DELETE FROM device_tokens WHERE session_id = ANY($1::uuid[])', [sessionIds]);
  return rowCount;
}

async function removeDevicesForUser(userId) {
  const { rowCount } = await query('DELETE FROM device_tokens WHERE user_id = $1', [userId]);
  return rowCount;
}

/** Scoped to the user: nobody can unregister someone else's phone. */
async function removeDevice(token, userId) {
  const { rowCount } = await query(
    'DELETE FROM device_tokens WHERE token = $1 AND user_id = $2', [token, userId]);
  return rowCount > 0;
}

async function tokensFor(userId) {
  const { rows } = await query(
    'SELECT token FROM device_tokens WHERE user_id = $1 ORDER BY last_seen_at DESC', [userId]);
  return rows.map((r) => r.token);
}

/** Tokens Firebase says are dead (app uninstalled, data cleared). */
async function removeTokens(tokens) {
  if (!tokens.length) return 0;
  const { rowCount } = await query(
    'DELETE FROM device_tokens WHERE token = ANY($1::text[])', [tokens]);
  return rowCount;
}

// ---------------------------------------------------------------------------
// Daily email summary
// ---------------------------------------------------------------------------

/**
 * Who gets tonight's summary: active, verified accounts with an email whose
 * Email switch is on — no preferences row means the default, which is on.
 * `userIds` narrows it (tests share the dev database).
 */
async function digestRecipients(userIds = null, digestDate = null) {
  const { rows } = await query(
    `SELECT u.id, u.full_name, u.email,
            (SELECT MAX(d.sent_at) FROM email_digests d WHERE d.user_id = u.id) AS last_sent_at,
            EXISTS (SELECT 1 FROM email_digests d
                    WHERE d.user_id = u.id AND d.digest_date = $2::date) AS sent_today
     FROM users u
     LEFT JOIN notification_preferences np ON np.user_id = u.id
     WHERE u.is_active AND u.is_verified AND u.email IS NOT NULL
       AND COALESCE(np.email_digest, TRUE)
       AND ($1::uuid[] IS NULL OR u.id = ANY($1::uuid[]))`,
    [userIds, digestDate],
  );
  return rows;
}

/** A user's notifications since a moment, newest first. */
async function notificationsSince(userId, since) {
  const { rows } = await query(
    `SELECT ${NOTIFICATION_COLUMNS} FROM notifications
     WHERE user_id = $1 AND created_at > $2
     ORDER BY created_at DESC`,
    [userId, since],
  );
  return rows;
}

/**
 * Claim today's summary for a user. Null when they already have one — which
 * is what keeps a half-hourly job from mailing anyone twice.
 */
async function claimDigest(userId, digestDate, itemCount) {
  const { rows } = await query(
    `INSERT INTO email_digests (user_id, digest_date, item_count)
     VALUES ($1, $2, $3)
     ON CONFLICT (user_id, digest_date) DO NOTHING
     RETURNING user_id`,
    [userId, digestDate, itemCount],
  );
  return rows[0] || null;
}

/** The mail did not go: release the claim so the next run can try again. */
async function releaseDigest(userId, digestDate) {
  await query('DELETE FROM email_digests WHERE user_id = $1 AND digest_date = $2',
    [userId, digestDate]);
}

/** The user's phone number, for SMS. Null when they have none. */
async function phoneOf(userId) {
  const { rows } = await query('SELECT phone FROM users WHERE id = $1', [userId]);
  return rows[0]?.phone || null;
}

/** The push adapter has handed this notification to at least one phone. */
async function markPushed(id) {
  await query('UPDATE notifications SET delivered_push = TRUE WHERE id = $1', [id]);
}

module.exports = {
  insert, findByUser, countUnread, markRead, markAllRead,
  upsertDevice, removeDevice, removeDevicesForSessions, removeDevicesForUser, tokensFor, removeTokens, markPushed, phoneOf,
  digestRecipients, notificationsSince, claimDigest, releaseDigest,
};
