const { query } = require('../../config/database');

async function all() {
  const { rows } = await query(
    `SELECT s.key, s.value, s.updated_at, u.email AS updated_by_email
     FROM system_settings s
     LEFT JOIN users u ON u.id = s.updated_by`,
  );
  return rows;
}

/** Row-locked, so two admins changing the same key record the right "from" value. */
async function findForUpdate(client, key) {
  const { rows } = await client.query(
    'SELECT key, value FROM system_settings WHERE key = $1 FOR UPDATE', [key]);
  return rows[0] || null;
}

async function upsert(client, { key, value, adminId }) {
  const { rows } = await client.query(
    `INSERT INTO system_settings (key, value, updated_by, updated_at)
     VALUES ($1, $2, $3, NOW())
     ON CONFLICT (key) DO UPDATE
       SET value = EXCLUDED.value, updated_by = EXCLUDED.updated_by, updated_at = NOW()
     RETURNING key, value, updated_at`,
    [key, JSON.stringify(value), adminId],
  );
  return rows[0];
}

async function insertHistory(client, { key, oldValue, newValue, adminId, adminEmail, reason }) {
  await client.query(
    `INSERT INTO system_settings_history
       (key, old_value, new_value, changed_by, changed_by_email, reason)
     VALUES ($1, $2, $3, $4, $5, $6)`,
    [key, oldValue === undefined ? null : JSON.stringify(oldValue), JSON.stringify(newValue),
      adminId, adminEmail || null, reason],
  );
}

async function history(key, limit = 50) {
  const { rows } = await query(
    `SELECT id, key, old_value, new_value, changed_by_email, reason, changed_at
     FROM system_settings_history
     WHERE ($1::text IS NULL OR key = $1)
     ORDER BY changed_at DESC, id DESC
     LIMIT $2`,
    [key ?? null, limit],
  );
  return rows;
}

module.exports = { all, findForUpdate, upsert, insertHistory, history };
