const { query, transaction } = require('../../config/database');

/**
 * Per content type: the table that holds it, and how to read it as one shape —
 * who wrote it (owner_id), who it is about (subject_id, for ratings), its text,
 * and where it sits. Table names come from this map, never from a request.
 *
 * Evidence (task proof, receipts, task_events, the risk log) has no entry, so
 * no code path here can reach it.
 */
const CONTENT = {
  message: {
    table: 'messages',
    sql: `SELECT m.id, m.sender_id AS owner_id, NULL::uuid AS subject_id, m.kind,
                 m.body AS text, m.attachment_id, m.duration_ms, m.hidden_at, m.created_at,
                 m.thread_id, t.kind AS context_kind, p.name AS context_name
          FROM messages m
          JOIN message_threads t ON t.id = m.thread_id
          JOIN parcels p ON p.id = t.parcel_id
          WHERE m.id = $1`,
  },
  profile_photo: {
    table: 'attachments',
    sql: `SELECT a.id, a.uploaded_by AS owner_id, NULL::uuid AS subject_id, 'photo' AS kind,
                 NULL AS text, a.id AS attachment_id, NULL::int AS duration_ms, a.hidden_at,
                 a.created_at, NULL::uuid AS thread_id, 'profile' AS context_kind,
                 NULL AS context_name
          FROM attachments a
          WHERE a.id = $1 AND a.kind = 'profile_photo'`,
  },
  worker_rating: {
    table: 'worker_ratings',
    sql: `SELECT r.id, r.manager_id AS owner_id, w.user_id AS subject_id, 'rating' AS kind,
                 r.feedback AS text, NULL::uuid AS attachment_id, NULL::int AS duration_ms,
                 r.hidden_at, r.created_at, NULL::uuid AS thread_id,
                 'worker_rating' AS context_kind, w.full_name AS context_name, r.stars
          FROM worker_ratings r
          JOIN workers w ON w.id = r.worker_id
          WHERE r.id = $1`,
  },
  manager_rating: {
    table: 'manager_ratings',
    sql: `SELECT r.id, r.landowner_id AS owner_id, r.manager_id AS subject_id, 'rating' AS kind,
                 r.note AS text, NULL::uuid AS attachment_id, NULL::int AS duration_ms,
                 r.hidden_at, r.created_at, NULL::uuid AS thread_id,
                 'manager_rating' AS context_kind, p.name AS context_name, r.stars
          FROM manager_ratings r
          JOIN parcels p ON p.id = r.parcel_id
          WHERE r.id = $1`,
  },
  task_comment: {
    table: 'task_comments',
    sql: `SELECT c.id, c.author_id AS owner_id, NULL::uuid AS subject_id, 'text' AS kind,
                 c.body AS text, NULL::uuid AS attachment_id, NULL::int AS duration_ms, c.hidden_at,
                 c.created_at, NULL::uuid AS thread_id, c.task_id, 'task' AS context_kind,
                 t.title AS context_name
          FROM task_comments c
          JOIN tasks t ON t.id = c.task_id
          WHERE c.id = $1`,
  },
  support_message: {
    table: 'support_messages',
    // Only what a user wrote: the team's own replies are not moderated here.
    sql: `SELECT m.id, m.author_id AS owner_id, NULL::uuid AS subject_id, 'text' AS kind,
                 m.body AS text, m.attachment_id, NULL::int AS duration_ms, m.hidden_at,
                 m.created_at, NULL::uuid AS thread_id, 'support' AS context_kind,
                 t.subject AS context_name
          FROM support_messages m
          JOIN support_tickets t ON t.id = m.ticket_id
          WHERE m.id = $1 AND NOT m.from_staff`,
  },
};

const ENTITY_TYPES = Object.keys(CONTENT);

async function findContent(entityType, entityId, client = null) {
  const def = CONTENT[entityType];
  if (!def) return null;
  const run = client ? client.query.bind(client) : query;
  const { rows } = await run(def.sql, [entityId]);
  return rows[0] || null;
}

/** Hide or restore. Sets a timestamp; the content itself is never touched. */
async function setHidden(client, entityType, entityId, hidden) {
  const { table } = CONTENT[entityType];
  const { rowCount } = await client.query(
    `UPDATE ${table} SET hidden_at = ${hidden ? 'COALESCE(hidden_at, NOW())' : 'NULL'} WHERE id = $1`,
    [entityId],
  );
  return rowCount === 1;
}

const REPORT_COLUMNS = `r.id, r.entity_type, r.entity_id, r.content_owner_id, r.reporter_id, r.source,
       r.reason, r.matched_terms, r.report_count, r.status, r.action, r.resolution_note,
       r.resolved_at, r.appeal_text, r.appealed_at, r.appeal_note, r.appeal_resolved_at,
       r.created_at, r.updated_at`;

/**
 * File a user's report, or add them to the live one for the same content.
 * The same person reporting twice is counted once.
 */
async function fileUserReport({ entityType, entityId, ownerId, reporterId, reason }) {
  return transaction(async (client) => {
    const { rows: live } = await client.query(
      `SELECT id FROM content_reports
       WHERE entity_type = $1 AND entity_id = $2 AND status IN ('open','appealed')
       FOR UPDATE`,
      [entityType, entityId],
    );
    let reportId = live[0]?.id;
    let joined = false;
    if (!reportId) {
      const { rows } = await client.query(
        `INSERT INTO content_reports (entity_type, entity_id, content_owner_id, reporter_id, source, reason)
         VALUES ($1, $2, $3, $4, 'user', $5)
         RETURNING id`,
        [entityType, entityId, ownerId, reporterId, reason],
      );
      reportId = rows[0].id;
    } else {
      joined = true;
    }
    const { rowCount } = await client.query(
      `INSERT INTO content_report_reporters (report_id, reporter_id, reason)
       VALUES ($1, $2, $3) ON CONFLICT DO NOTHING`,
      [reportId, reporterId, reason],
    );
    if (joined && rowCount === 1) {
      await client.query(
        `UPDATE content_reports SET report_count = report_count + 1, updated_at = NOW() WHERE id = $1`,
        [reportId],
      );
    }
    const { rows } = await client.query(
      `SELECT ${REPORT_COLUMNS} FROM content_reports r WHERE r.id = $1`, [reportId]);
    return { report: rows[0], alreadyReported: joined && rowCount === 0 };
  });
}

/** The word list's report. Content already in the queue is left as it is. */
async function fileWordListReport({ entityType, entityId, ownerId, terms }) {
  const { rows } = await query(
    `INSERT INTO content_reports
       (entity_type, entity_id, content_owner_id, reporter_id, source, reason, matched_terms)
     VALUES ($1, $2, $3, NULL, 'word_list', 'Flagged by word list', $4)
     ON CONFLICT (entity_type, entity_id) WHERE status IN ('open','appealed') DO NOTHING
     RETURNING id`,
    [entityType, entityId, ownerId, terms],
  );
  return rows[0] || null;
}

async function queue({ statuses, source, entityType, limit, offset }) {
  const params = [statuses, source ?? null, entityType ?? null];
  const where = `r.status = ANY($1::text[])
                 AND ($2::text IS NULL OR r.source = $2)
                 AND ($3::text IS NULL OR r.entity_type = $3)`;
  const { rows: count } = await query(
    `SELECT COUNT(*)::int AS n FROM content_reports r WHERE ${where}`, params);
  const { rows } = await query(
    `SELECT ${REPORT_COLUMNS},
            o.full_name AS owner_name, o.email AS owner_email, o.role AS owner_role,
            rp.full_name AS reporter_name,
            rb.email AS resolved_by_email, ab.email AS appeal_resolved_by_email
     FROM content_reports r
     LEFT JOIN users o  ON o.id = r.content_owner_id
     LEFT JOIN users rp ON rp.id = r.reporter_id
     LEFT JOIN users rb ON rb.id = r.resolved_by
     LEFT JOIN users ab ON ab.id = r.appeal_resolved_by
     WHERE ${where}
     -- Appeals first (someone is waiting on a decision about them), then the
     -- most-reported, then the oldest.
     ORDER BY (r.status = 'appealed') DESC, r.report_count DESC, r.created_at ASC
     LIMIT $4 OFFSET $5`,
    [...params, limit, offset],
  );
  return { reports: rows, total: count[0].n };
}

async function summary() {
  const { rows } = await query(
    `SELECT COUNT(*) FILTER (WHERE status = 'open')::int AS open,
            COUNT(*) FILTER (WHERE status = 'appealed')::int AS appealed,
            COUNT(*) FILTER (WHERE status = 'open' AND source = 'word_list')::int AS open_word_list
     FROM content_reports`,
  );
  return rows[0];
}

async function findReport(id, client = null) {
  const run = client ? client.query.bind(client) : query;
  const { rows } = await run(
    `SELECT ${REPORT_COLUMNS} FROM content_reports r WHERE r.id = $1${client ? ' FOR UPDATE' : ''}`,
    [id],
  );
  return rows[0] || null;
}

async function resolve(client, id, { status, action, note, adminId }) {
  const { rows } = await client.query(
    `UPDATE content_reports
        SET status = $2, action = $3, resolution_note = $4, resolved_by = $5,
            resolved_at = NOW(), updated_at = NOW()
      WHERE id = $1 AND status = 'open'
      RETURNING id`,
    [id, status, action, note, adminId],
  );
  return rows.length === 1;
}

async function appeal(id, ownerId, text) {
  const { rows } = await query(
    `UPDATE content_reports
        SET status = 'appealed', appeal_text = $3, appealed_at = NOW(), updated_at = NOW()
      WHERE id = $1 AND content_owner_id = $2 AND status = 'actioned' AND appealed_at IS NULL
      RETURNING id`,
    [id, ownerId, text],
  );
  return rows.length === 1;
}

async function decideAppeal(client, id, { status, note, adminId }) {
  const { rows } = await client.query(
    `UPDATE content_reports
        SET status = $2, appeal_note = $3, appeal_resolved_by = $4,
            appeal_resolved_at = NOW(), updated_at = NOW()
      WHERE id = $1 AND status = 'appealed'
      RETURNING id`,
    [id, status, note, adminId],
  );
  return rows.length === 1;
}

/** Decisions about the caller's own content, newest first — what the app shows and lets them appeal. */
async function forOwner(ownerId) {
  const { rows } = await query(
    `SELECT ${REPORT_COLUMNS}
     FROM content_reports r
     WHERE r.content_owner_id = $1 AND r.action IN ('warn','hide')
     ORDER BY r.resolved_at DESC
     LIMIT 50`,
    [ownerId],
  );
  return rows;
}

/** Is this attachment the subject of a report (directly, or as a voice message's audio)? */
async function attachmentIsReported(attachmentId) {
  const { rows } = await query(
    `SELECT 1 FROM content_reports r
     WHERE (r.entity_type = 'profile_photo' AND r.entity_id = $1)
        OR (r.entity_type = 'message'
            AND r.entity_id IN (SELECT id FROM messages WHERE attachment_id = $1))
     LIMIT 1`,
    [attachmentId],
  );
  return rows.length > 0;
}

module.exports = {
  ENTITY_TYPES, findContent, setHidden, fileUserReport, fileWordListReport,
  queue, summary, findReport, resolve, appeal, decideAppeal, forOwner, attachmentIsReported,
};
