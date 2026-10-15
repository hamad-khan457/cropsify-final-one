const { query } = require('../../config/database');

/** How long a key is remembered. The app's queue never holds anything this long. */
const KEEP_DAYS = 7;

/**
 * Reserve a key before running the request. True when this call reserved it;
 * false when it already exists (a replay, or the same request still running).
 * A reservation has status_code 0 until the response is stored.
 */
async function claim(userId, key, method, path) {
  const { rowCount } = await query(
    `INSERT INTO idempotency_keys (user_id, key, method, path, status_code, response)
     VALUES ($1, $2, $3, $4, 0, '{}'::jsonb)
     ON CONFLICT (user_id, key) DO NOTHING`,
    [userId, key, method, path],
  );
  return rowCount === 1;
}

async function find(userId, key) {
  const { rows } = await query(
    `SELECT method, path, status_code, response FROM idempotency_keys
     WHERE user_id = $1 AND key = $2`,
    [userId, key],
  );
  return rows[0] || null;
}

/** The request succeeded: keep its reply for any retry. */
async function complete(userId, key, statusCode, response) {
  await query(
    `UPDATE idempotency_keys SET status_code = $3, response = $4
     WHERE user_id = $1 AND key = $2`,
    [userId, key, statusCode, JSON.stringify(response ?? {})],
  );
}

/** The request failed: forget the key so a retry runs it again. */
async function release(userId, key) {
  await query('DELETE FROM idempotency_keys WHERE user_id = $1 AND key = $2', [userId, key]);
}

async function prune() {
  const { rowCount } = await query(
    `DELETE FROM idempotency_keys WHERE created_at < NOW() - make_interval(days => $1)`,
    [KEEP_DAYS],
  );
  return { pruned: rowCount };
}

module.exports = { claim, find, complete, release, prune, KEEP_DAYS };
