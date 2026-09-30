const { query } = require('../../config/database');

const THREAD_COLUMNS = `id, parcel_id, landowner_id, manager_id, last_message_at, created_at`;

/**
 * Open the thread for this pair on this parcel, or return the existing one.
 * ON CONFLICT rather than a select-then-insert: two taps arriving together must
 * not fork the conversation.
 */
async function openThread({ parcelId, landownerId, managerId }) {
  const { rows } = await query(
    `INSERT INTO message_threads (parcel_id, landowner_id, manager_id)
     VALUES ($1,$2,$3)
     ON CONFLICT (parcel_id, landowner_id, manager_id)
       DO UPDATE SET parcel_id = EXCLUDED.parcel_id
     RETURNING ${THREAD_COLUMNS}`,
    [parcelId, landownerId, managerId],
  );
  return rows[0];
}

async function findThreadById(id) {
  const { rows } = await query(`SELECT ${THREAD_COLUMNS} FROM message_threads WHERE id = $1`, [id]);
  return rows[0] || null;
}

/**
 * Every thread the caller is part of, with the other person's name, the last
 * line, and how many they have not read.
 *
 * `other` is picked with a CASE rather than two queries: the caller is one side
 * or the other, and which side decides whose name to show.
 */
async function listThreads(userId) {
  const { rows } = await query(
    `SELECT t.id, t.parcel_id, t.landowner_id, t.manager_id, t.last_message_at, t.created_at,
            p.name AS parcel_name,
            CASE WHEN t.landowner_id = $1 THEN t.manager_id ELSE t.landowner_id END
              AS other_user_id,
            CASE WHEN t.landowner_id = $1 THEN m.full_name ELSE o.full_name END
              AS other_user_name,
            CASE WHEN t.landowner_id = $1 THEN 'manager' ELSE 'landowner' END
              AS other_user_role,
            (SELECT body FROM messages x WHERE x.thread_id = t.id
              ORDER BY x.created_at DESC LIMIT 1) AS last_message,
            (SELECT COUNT(*)::int FROM messages x
              WHERE x.thread_id = t.id AND x.read_at IS NULL
                AND x.sender_id IS DISTINCT FROM $1) AS unread_count
     FROM message_threads t
     JOIN parcels p ON p.id = t.parcel_id
     JOIN users o   ON o.id = t.landowner_id
     JOIN users m   ON m.id = t.manager_id
     WHERE (t.landowner_id = $1 OR t.manager_id = $1) AND p.is_active
       -- Being a named participant is not enough. The same rule the single-thread
       -- read applies has to hold here too, or a revoked manager keeps seeing
       -- every conversation in their list — last message and all.
       AND (p.owner_id = $1
            OR EXISTS (SELECT 1 FROM parcel_managers pm
                       WHERE pm.parcel_id = t.parcel_id AND pm.manager_id = $1 AND pm.is_active))
     ORDER BY t.last_message_at DESC NULLS LAST, t.created_at DESC`,
    [userId],
  );
  return rows;
}

async function listMessages(threadId, { limit = 50, before } = {}) {
  const { rows } = await query(
    `SELECT m.id, m.thread_id, m.sender_id, m.body, m.read_at, m.created_at,
            u.full_name AS sender_name
     FROM messages m
     LEFT JOIN users u ON u.id = m.sender_id
     WHERE m.thread_id = $1 AND ($2::timestamptz IS NULL OR m.created_at < $2)
     ORDER BY m.created_at DESC
     LIMIT $3`,
    [threadId, before ?? null, limit],
  );
  // Newest-first from the database so LIMIT takes the most recent page;
  // reversed here so the caller reads it in conversation order.
  return rows.reverse();
}

async function sendMessage({ threadId, senderId, body }) {
  const { rows } = await query(
    `WITH inserted AS (
       INSERT INTO messages (thread_id, sender_id, body)
       VALUES ($1,$2,$3)
       RETURNING id, thread_id, sender_id, body, read_at, created_at
     ), touched AS (
       UPDATE message_threads SET last_message_at = NOW() WHERE id = $1
     )
     SELECT * FROM inserted`,
    [threadId, senderId, body],
  );
  return rows[0];
}

/**
 * Mark everything the caller did not send as read.
 * `IS DISTINCT FROM` rather than `<>` so a message whose sender was deleted
 * (sender_id NULL) still counts as someone else's.
 */
async function markThreadRead(threadId, userId) {
  const { rows } = await query(
    `UPDATE messages SET read_at = NOW()
     WHERE thread_id = $1 AND read_at IS NULL AND sender_id IS DISTINCT FROM $2
     RETURNING id`,
    [threadId, userId],
  );
  return rows.length;
}

async function unreadTotal(userId) {
  const { rows } = await query(
    `SELECT COUNT(*)::int AS count
     FROM messages m
     JOIN message_threads t ON t.id = m.thread_id
     JOIN parcels p         ON p.id = t.parcel_id AND p.is_active
     WHERE (t.landowner_id = $1 OR t.manager_id = $1)
       -- Same access rule as listThreads: a revoked manager's badge must not keep
       -- counting messages they can no longer open.
       AND (p.owner_id = $1
            OR EXISTS (SELECT 1 FROM parcel_managers pm
                       WHERE pm.parcel_id = t.parcel_id AND pm.manager_id = $1 AND pm.is_active))
       AND m.read_at IS NULL AND m.sender_id IS DISTINCT FROM $1`,
    [userId],
  );
  return rows[0].count;
}

module.exports = {
  openThread, findThreadById, listThreads, listMessages, sendMessage,
  markThreadRead, unreadTotal, THREAD_COLUMNS,
};
