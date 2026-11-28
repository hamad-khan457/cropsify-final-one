const { query } = require('../../config/database');

const THREAD_COLUMNS = `id, kind, parcel_id, landowner_id, manager_id, worker_user_id,
       last_message_at, created_at`;

const MESSAGE_COLUMNS = `id, thread_id, sender_id, kind, body, attachment_id, duration_ms,
       read_at, created_at`;

/**
 * The two people in a thread, as columns `a` and `b`:
 *   landowner_manager  a = landowner, b = manager
 *   manager_worker     a = manager,   b = worker
 * Written once here so every query agrees on who is in a conversation.
 */
const PARTY_A = `CASE t.kind WHEN 'landowner_manager' THEN t.landowner_id ELSE t.manager_id END`;
const PARTY_B = `CASE t.kind WHEN 'landowner_manager' THEN t.manager_id ELSE t.worker_user_id END`;

/**
 * The caller ($1) may see a thread while *they* are still on its parcel in the
 * role the thread names them in: the owner, an actively assigned manager, or an
 * active worker. Being named in the thread is not enough — a manager whose
 * assignment was revoked keeps their account, and without this they would keep
 * reading (and writing) about a farm they no longer work on. The other side
 * keeps the record: a landowner still sees what a removed manager said.
 */
const CALLER_STILL_ON_PARCEL = `(
  p.is_active AND (
    (t.kind = 'landowner_manager' AND t.landowner_id = $1 AND p.owner_id = $1)
    OR (t.manager_id = $1 AND EXISTS (
          SELECT 1 FROM parcel_managers pm
          WHERE pm.parcel_id = t.parcel_id AND pm.manager_id = $1 AND pm.is_active))
    OR (t.kind = 'manager_worker' AND t.worker_user_id = $1 AND EXISTS (
          SELECT 1 FROM workers w
          WHERE w.parcel_id = t.parcel_id AND w.user_id = $1 AND w.is_active))
  )
)`;

/**
 * Open the thread for this pair on this parcel, or return the existing one.
 * ON CONFLICT rather than a select-then-insert: two taps arriving together must
 * not fork the conversation. Each kind has its own uniqueness rule.
 */
async function openThread({ kind, parcelId, landownerId, managerId, workerUserId }) {
  const conflict = kind === 'manager_worker'
    ? `ON CONFLICT (parcel_id, manager_id, worker_user_id) WHERE kind = 'manager_worker'`
    : 'ON CONFLICT (parcel_id, landowner_id, manager_id)';
  const { rows } = await query(
    `INSERT INTO message_threads (kind, parcel_id, landowner_id, manager_id, worker_user_id)
     VALUES ($1,$2,$3,$4,$5)
     ${conflict} DO UPDATE SET parcel_id = EXCLUDED.parcel_id
     RETURNING ${THREAD_COLUMNS}`,
    [kind, parcelId, landownerId ?? null, managerId, workerUserId ?? null],
  );
  return rows[0];
}

/**
 * The conversation these two people already have, on whichever parcel it was
 * started. One manager on two of a landowner's parcels is one person to talk
 * to, not two threads (see migration 043).
 */
async function findPairThread({ kind, landownerId, managerId, workerUserId }) {
  const { rows } = await query(
    `SELECT ${THREAD_COLUMNS} FROM message_threads
     WHERE kind = $1 AND manager_id = $2
       AND (CASE WHEN $1 = 'manager_worker' THEN worker_user_id = $4 ELSE landowner_id = $3 END)
     ORDER BY last_message_at DESC NULLS LAST, created_at DESC
     LIMIT 1`,
    [kind, managerId, landownerId ?? null, workerUserId ?? null],
  );
  return rows[0] || null;
}

/**
 * Hang a conversation on a parcel the two still share. Visibility follows the
 * thread's parcel, so a thread left on a parcel the manager has since lost is
 * moved — history and all — to the one that now connects them.
 */
async function moveThreadToParcel(threadId, parcelId) {
  const { rows } = await query(
    `UPDATE message_threads SET parcel_id = $2 WHERE id = $1 RETURNING ${THREAD_COLUMNS}`,
    [threadId, parcelId],
  );
  return rows[0];
}

async function findThreadById(id) {
  const { rows } = await query(`SELECT ${THREAD_COLUMNS} FROM message_threads WHERE id = $1`, [id]);
  return rows[0] || null;
}

/** Whether this participant may still see the thread (see CALLER_STILL_ON_PARCEL). */
async function canSeeThread(threadId, userId) {
  const { rows } = await query(
    `SELECT ${CALLER_STILL_ON_PARCEL} AS visible
     FROM message_threads t JOIN parcels p ON p.id = t.parcel_id
     WHERE t.id = $2`,
    [userId, threadId],
  );
  return Boolean(rows[0]?.visible);
}

/**
 * Every live thread the caller is in, with the other person's name and role,
 * the last line (or "voice message"), and how many they have not read.
 */
async function listThreads(userId) {
  const { rows } = await query(
    `WITH th AS (
       SELECT t.*, ${PARTY_A} AS party_a, ${PARTY_B} AS party_b, p.name AS parcel_name
       FROM message_threads t
       JOIN parcels p ON p.id = t.parcel_id
       WHERE $1 IN (${PARTY_A}, ${PARTY_B}) AND ${CALLER_STILL_ON_PARCEL}
     )
     SELECT th.id, th.kind, th.parcel_id, th.parcel_name, th.landowner_id, th.manager_id,
            th.worker_user_id, th.last_message_at, th.created_at,
            other.id AS other_user_id,
            other.full_name AS other_user_name,
            CASE
              WHEN th.kind = 'landowner_manager' THEN
                CASE WHEN th.party_a = $1 THEN 'manager' ELSE 'landowner' END
              ELSE CASE WHEN th.party_a = $1 THEN 'worker' ELSE 'manager' END
            END AS other_user_role,
            last.kind AS last_message_kind,
            -- A message a moderator hid is never previewed (FE-2).
            CASE WHEN last.hidden_at IS NULL THEN last.body ELSE '' END AS last_message,
            (last.hidden_at IS NOT NULL) AS last_message_hidden,
            last.duration_ms AS last_message_duration_ms,
            (SELECT COUNT(*)::int FROM messages x
              WHERE x.thread_id = th.id AND x.read_at IS NULL
                AND x.sender_id IS DISTINCT FROM $1) AS unread_count
     FROM th
     JOIN users other ON other.id = CASE WHEN th.party_a = $1 THEN th.party_b ELSE th.party_a END
     LEFT JOIN LATERAL (
       SELECT kind, body, duration_ms, hidden_at FROM messages x
       WHERE x.thread_id = th.id ORDER BY x.created_at DESC LIMIT 1
     ) last ON TRUE
     ORDER BY th.last_message_at DESC NULLS LAST, th.created_at DESC`,
    [userId],
  );
  return rows;
}

async function listMessages(threadId, { limit = 50, before } = {}) {
  const { rows } = await query(
    // A hidden message keeps its place in the conversation but not its words or
    // its audio: hidden_at is set, body is empty and the recording is withheld.
    `SELECT m.id, m.thread_id, m.sender_id, m.kind,
            CASE WHEN m.hidden_at IS NULL THEN m.body ELSE '' END AS body,
            CASE WHEN m.hidden_at IS NULL THEN m.attachment_id END AS attachment_id,
            m.duration_ms, m.hidden_at,
            m.read_at, m.created_at, u.full_name AS sender_name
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

async function sendMessage({ threadId, senderId, kind = 'text', body = '', attachmentId, durationMs }) {
  const { rows } = await query(
    `WITH inserted AS (
       INSERT INTO messages (thread_id, sender_id, kind, body, attachment_id, duration_ms)
       VALUES ($1,$2,$3,$4,$5,$6)
       RETURNING ${MESSAGE_COLUMNS}
     ), touched AS (
       UPDATE message_threads SET last_message_at = NOW() WHERE id = $1
     )
     SELECT * FROM inserted`,
    [threadId, senderId, kind, body, attachmentId ?? null, durationMs ?? null],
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

/** Same participant and liveness rules as listThreads, so the badge never counts what cannot be opened. */
async function unreadTotal(userId) {
  const { rows } = await query(
    `SELECT COUNT(*)::int AS count
     FROM messages m
     JOIN message_threads t ON t.id = m.thread_id
     JOIN parcels p         ON p.id = t.parcel_id
     WHERE $1 IN (${PARTY_A}, ${PARTY_B}) AND ${CALLER_STILL_ON_PARCEL}
       AND m.read_at IS NULL AND m.sender_id IS DISTINCT FROM $1`,
    [userId],
  );
  return rows[0].count;
}

/** The thread a voice recording was sent in — to decide who may hear it. */
async function threadOfAttachment(attachmentId) {
  const { rows } = await query(
    'SELECT thread_id FROM messages WHERE attachment_id = $1 AND hidden_at IS NULL LIMIT 1',
    [attachmentId]);
  return rows[0]?.thread_id || null;
}

/**
 * Everyone the caller may start a conversation with, one row per person and
 * parcel — the chain of responsibility, nothing wider:
 *   landowner → the managers assigned to their parcels
 *   manager   → the owner of each parcel they manage, and that parcel's workers
 *               who have a Cropsify account
 *   worker    → the managers of the parcel they work on
 */
async function contacts(userId) {
  // One row per person, not per person and parcel: a manager on two of the
  // landowner's parcels is one person to write to. `parcel_id` is any one of
  // the parcels that connects them (openThread reuses the pair's existing
  // conversation whichever it is); `parcel_name` names them all.
  const { rows } = await query(
    `WITH c AS (
     -- landowner → managers
     SELECT u.id AS user_id, u.full_name, 'manager' AS role, p.id AS parcel_id, p.name AS parcel_name
     FROM parcels p
     JOIN parcel_managers pm ON pm.parcel_id = p.id AND pm.is_active
     JOIN users u ON u.id = pm.manager_id AND u.is_active
     WHERE p.owner_id = $1 AND p.is_active
     UNION ALL
     -- manager → landowner
     SELECT u.id, u.full_name, 'landowner', p.id, p.name
     FROM parcel_managers pm
     JOIN parcels p ON p.id = pm.parcel_id AND p.is_active
     JOIN users u ON u.id = p.owner_id AND u.is_active
     WHERE pm.manager_id = $1 AND pm.is_active
     UNION ALL
     -- manager → workers with an account
     SELECT u.id, u.full_name, 'worker', p.id, p.name
     FROM parcel_managers pm
     JOIN parcels p ON p.id = pm.parcel_id AND p.is_active
     JOIN workers w ON w.parcel_id = p.id AND w.is_active AND w.user_id IS NOT NULL
     JOIN users u ON u.id = w.user_id AND u.is_active
     WHERE pm.manager_id = $1 AND pm.is_active
     UNION ALL
     -- worker → managers
     SELECT u.id, u.full_name, 'manager', p.id, p.name
     FROM workers w
     JOIN parcels p ON p.id = w.parcel_id AND p.is_active
     JOIN parcel_managers pm ON pm.parcel_id = p.id AND pm.is_active
     JOIN users u ON u.id = pm.manager_id AND u.is_active
     WHERE w.user_id = $1 AND w.is_active
     )
     SELECT user_id, full_name, role,
            (array_agg(parcel_id ORDER BY parcel_name, parcel_id))[1] AS parcel_id,
            string_agg(parcel_name, ' · ' ORDER BY parcel_name) AS parcel_name,
            array_agg(parcel_name ORDER BY parcel_name) AS parcel_names
     FROM c
     GROUP BY user_id, full_name, role
     ORDER BY role, full_name`,
    [userId],
  );
  return rows;
}

/** Is this user an active worker on this parcel? */
async function isWorkerOnParcel(userId, parcelId) {
  const { rows } = await query(
    `SELECT 1 FROM workers WHERE user_id = $1 AND parcel_id = $2 AND is_active LIMIT 1`,
    [userId, parcelId],
  );
  return rows.length > 0;
}

/** Is this user actively assigned as a manager of this parcel? */
async function isManagerOfParcel(userId, parcelId) {
  const { rows } = await query(
    `SELECT 1 FROM parcel_managers WHERE manager_id = $1 AND parcel_id = $2 AND is_active LIMIT 1`,
    [userId, parcelId],
  );
  return rows.length > 0;
}

async function parcelOwner(parcelId) {
  const { rows } = await query(
    'SELECT owner_id, name FROM parcels WHERE id = $1 AND is_active', [parcelId]);
  return rows[0] || null;
}

module.exports = {
  openThread, findPairThread, moveThreadToParcel, findThreadById, canSeeThread, listThreads, listMessages, sendMessage,
  markThreadRead, unreadTotal, threadOfAttachment, contacts,
  isWorkerOnParcel, isManagerOfParcel, parcelOwner, THREAD_COLUMNS,
};
