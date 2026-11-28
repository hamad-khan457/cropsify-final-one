const { query } = require('../../config/database');

const COLUMNS = `a.id, a.title, a.body, a.body_ur, a.target_roles, a.starts_at, a.ends_at,
       a.pushed_at, a.created_at`;

async function insert(client, { title, body, bodyUr, targetRoles, startsAt, endsAt, createdBy }) {
  const { rows } = await client.query(
    `INSERT INTO announcements AS a (title, body, body_ur, target_roles, starts_at, ends_at, created_by)
     VALUES ($1, $2, $3, $4, COALESCE($5::timestamptz, NOW()), $6, $7)
     RETURNING ${COLUMNS}`,
    [title, body, bodyUr || null, targetRoles, startsAt || null, endsAt || null, createdBy],
  );
  return rows[0];
}

/** Every announcement, newest first, with how far it reached. */
async function list(limit = 100) {
  const { rows } = await query(
    `SELECT ${COLUMNS}, u.email AS created_by_email,
            CASE WHEN a.starts_at > NOW() THEN 'scheduled'
                 WHEN a.ends_at IS NOT NULL AND a.ends_at <= NOW() THEN 'ended'
                 ELSE 'active' END AS status,
            (SELECT COUNT(*)::int FROM notifications n
              WHERE n.type = 'announcement' AND n.entity_id = a.id) AS notified,
            (SELECT COUNT(*)::int FROM announcement_dismissals d
              WHERE d.announcement_id = a.id) AS dismissed
     FROM announcements a
     LEFT JOIN users u ON u.id = a.created_by
     ORDER BY a.starts_at DESC
     LIMIT $1`,
    [limit],
  );
  return rows;
}

async function findById(id) {
  const { rows } = await query(`SELECT ${COLUMNS} FROM announcements a WHERE a.id = $1`, [id]);
  return rows[0] || null;
}

/**
 * End it now. One not yet started is ended before it begins: its start is
 * brought back a second so the window stays well-formed (ends_at > starts_at)
 * and it can never be shown or pushed.
 */
async function endNow(client, id) {
  const { rows } = await client.query(
    `UPDATE announcements AS a
        SET starts_at = LEAST(starts_at, NOW() - INTERVAL '1 second'), ends_at = NOW()
      WHERE id = $1 AND (ends_at IS NULL OR ends_at > NOW())
      RETURNING ${COLUMNS}`,
    [id],
  );
  return rows[0] || null;
}

/** Live for this role, not dismissed by this user. */
async function activeFor(userId, role) {
  const { rows } = await query(
    `SELECT ${COLUMNS}
     FROM announcements a
     WHERE $2 = ANY(a.target_roles)
       AND a.starts_at <= NOW() AND (a.ends_at IS NULL OR a.ends_at > NOW())
       AND NOT EXISTS (SELECT 1 FROM announcement_dismissals d
                        WHERE d.announcement_id = a.id AND d.user_id = $1)
     ORDER BY a.starts_at DESC
     LIMIT 5`,
    [userId, role],
  );
  return rows;
}

async function dismiss(id, userId) {
  await query(
    `INSERT INTO announcement_dismissals (announcement_id, user_id)
     VALUES ($1, $2) ON CONFLICT DO NOTHING`,
    [id, userId],
  );
}

/**
 * Claim the announcements whose window has opened and that nobody has pushed.
 * Claiming and selecting are one statement, so two runs cannot both push one.
 */
async function claimDue(ids = null) {
  const { rows } = await query(
    `UPDATE announcements AS a SET pushed_at = NOW()
      WHERE a.id IN (
        SELECT id FROM announcements
         WHERE pushed_at IS NULL AND starts_at <= NOW()
           AND (ends_at IS NULL OR ends_at > NOW())
           AND ($1::uuid[] IS NULL OR id = ANY($1))
         FOR UPDATE SKIP LOCKED)
      RETURNING ${COLUMNS}`,
    [ids],
  );
  return rows;
}

/** Everyone the announcement is for: active accounts in its roles, with their language. */
async function recipients(roles) {
  const { rows } = await query(
    'SELECT id, role, lang FROM users WHERE role = ANY($1::text[]) AND is_active',
    [roles],
  );
  return rows;
}

async function langOf(userId) {
  const { rows } = await query('SELECT lang FROM users WHERE id = $1', [userId]);
  return rows[0]?.lang ?? null;
}

module.exports = { insert, list, findById, endNow, activeFor, dismiss, claimDue, recipients, langOf };
