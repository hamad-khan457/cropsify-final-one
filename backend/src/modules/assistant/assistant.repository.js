const { query } = require('../../config/database');

const SESSION_COLUMNS = `
  s.id, s.user_id, s.title, s.parcel_id, s.crop_id, s.state, s.created_at, s.last_message_at`;
const MESSAGE_COLUMNS = `
  m.id, m.session_id, m.role, m.content, m.lang, m.intent, m.intent_confidence, m.route,
  m.citations, m.warnings, m.scan_id, m.model, m.prompt_tokens, m.completion_tokens,
  m.latency_ms, m.status, m.created_at`;

async function createSession({ userId, title, parcelId, cropId }) {
  const { rows } = await query(
    `INSERT INTO assistant_sessions AS s (user_id, title, parcel_id, crop_id)
     VALUES ($1, $2, $3, $4)
     RETURNING ${SESSION_COLUMNS}`,
    [userId, title || null, parcelId || null, cropId || null],
  );
  return rows[0];
}

/** The user's open conversations, most recent first, each with its last message. */
async function listSessions(userId, { limit = 30 } = {}) {
  const { rows } = await query(
    `SELECT ${SESSION_COLUMNS},
            (SELECT left(m.content, 140) FROM assistant_messages m
              WHERE m.session_id = s.id ORDER BY m.created_at DESC LIMIT 1) AS last_message,
            (SELECT count(*)::int FROM assistant_messages m WHERE m.session_id = s.id) AS message_count
       FROM assistant_sessions s
      WHERE s.user_id = $1 AND s.archived_at IS NULL
      ORDER BY s.last_message_at DESC
      LIMIT $2`,
    [userId, limit],
  );
  return rows;
}

/** One conversation, only if it is this user's and not archived. */
async function findSession(userId, sessionId) {
  const { rows } = await query(
    `SELECT ${SESSION_COLUMNS} FROM assistant_sessions s
      WHERE s.id = $1 AND s.user_id = $2 AND s.archived_at IS NULL`,
    [sessionId, userId],
  );
  return rows[0] || null;
}

async function archiveSession(userId, sessionId) {
  const { rowCount } = await query(
    `UPDATE assistant_sessions SET archived_at = NOW()
      WHERE id = $1 AND user_id = $2 AND archived_at IS NULL`,
    [sessionId, userId],
  );
  return rowCount > 0;
}

/** Oldest first. `before` pages backwards from a message's time. */
async function listMessages(sessionId, { limit = 50, before = null } = {}) {
  const { rows } = await query(
    `SELECT ${MESSAGE_COLUMNS} FROM assistant_messages m
      WHERE m.session_id = $1 AND ($3::timestamptz IS NULL OR m.created_at < $3)
      ORDER BY m.created_at DESC, m.id DESC LIMIT $2`,
    [sessionId, limit, before],
  );
  return rows.reverse();
}

async function insertMessage(m) {
  const { rows } = await query(
    `INSERT INTO assistant_messages AS m
       (session_id, role, content, lang, intent, intent_confidence, route, citations, warnings,
        scan_id, model, prompt_tokens, completion_tokens, latency_ms, status)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15)
     RETURNING ${MESSAGE_COLUMNS}`,
    [m.sessionId, m.role, m.content, m.lang || null, m.intent || null, m.intentConfidence ?? null,
      m.route || null, JSON.stringify(m.citations || []), JSON.stringify(m.warnings || []),
      m.scanId || null, m.model || null, m.promptTokens ?? null, m.completionTokens ?? null,
      m.latencyMs ?? null, m.status || 'complete'],
  );
  return rows[0];
}

/** Bump the conversation's time; set its title and state only when given. */
async function touchSession(sessionId, { title, state, cropId } = {}) {
  await query(
    `UPDATE assistant_sessions SET
       last_message_at = NOW(),
       title   = COALESCE(title, $2),
       state   = COALESCE($3::jsonb, state),
       crop_id = COALESCE($4, crop_id)
     WHERE id = $1`,
    [sessionId, title || null, state === undefined ? null : JSON.stringify(state), cropId || null],
  );
}

/** Questions this user asked since a moment (their daily allowance). */
async function countUserMessagesSince(userId, since) {
  const { rows } = await query(
    `SELECT count(*)::int AS n
       FROM assistant_messages m JOIN assistant_sessions s ON s.id = m.session_id
      WHERE s.user_id = $1 AND m.role = 'user' AND m.created_at >= $2`,
    [userId, since],
  );
  return rows[0].n;
}

module.exports = {
  createSession, listSessions, findSession, archiveSession, listMessages, insertMessage,
  touchSession, countUserMessagesSince,
};
