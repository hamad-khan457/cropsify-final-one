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

module.exports = { insert, findByUser, countUnread, markRead, markAllRead };
