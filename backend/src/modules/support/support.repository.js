const { query, transaction } = require('../../config/database');

const TICKET_COLUMNS = `
  t.id, t.ref, t.user_id, t.topic, t.subject, t.priority, t.status, t.diagnostics,
  t.rating, t.rating_note, t.resolved_at, t.last_message_at, t.created_at, t.updated_at`;

// ---------------------------------------------------------------------------
// FAQs
// ---------------------------------------------------------------------------

/** Published FAQs for one role, in reading order. */
async function faqsForRole(role) {
  const { rows } = await query(
    `SELECT id, slug, category, question, answer, question_ur, answer_ur, sort_order
       FROM support_faqs
      WHERE is_published AND $1 = ANY(roles)
      ORDER BY category, sort_order, question`,
    [role],
  );
  return rows;
}

/** Every FAQ, published or not — the admin's editor. */
async function allFaqs() {
  const { rows } = await query(
    `SELECT id, slug, category, roles, question, answer, question_ur, answer_ur,
            sort_order, is_published, updated_at
       FROM support_faqs
      ORDER BY category, sort_order, question`,
  );
  return rows;
}

async function insertFaq(f, adminId) {
  const { rows } = await query(
    `INSERT INTO support_faqs (slug, category, roles, question, answer, question_ur, answer_ur,
                               sort_order, is_published, updated_by)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
     RETURNING *`,
    [f.slug, f.category, f.roles, f.question, f.answer, f.questionUr, f.answerUr,
      f.sortOrder, f.isPublished, adminId],
  );
  return rows[0];
}

/** Only the fields given change; the rest keep their value. */
async function updateFaq(id, f, adminId) {
  const { rows } = await query(
    `UPDATE support_faqs SET
       category     = COALESCE($2, category),
       roles        = COALESCE($3, roles),
       question     = COALESCE($4, question),
       answer       = COALESCE($5, answer),
       question_ur  = CASE WHEN $6::boolean THEN $7 ELSE question_ur END,
       answer_ur    = CASE WHEN $8::boolean THEN $9 ELSE answer_ur END,
       sort_order   = COALESCE($10, sort_order),
       is_published = COALESCE($11, is_published),
       updated_by   = $12,
       updated_at   = NOW()
     WHERE id = $1
     RETURNING *`,
    [id, f.category ?? null, f.roles ?? null, f.question ?? null, f.answer ?? null,
      f.questionUr !== undefined, f.questionUr ?? null,
      f.answerUr !== undefined, f.answerUr ?? null,
      f.sortOrder ?? null, f.isPublished ?? null, adminId],
  );
  return rows[0] || null;
}

// ---------------------------------------------------------------------------
// Tickets
// ---------------------------------------------------------------------------

/** Requests still waiting on someone — the cap on how many one person may hold. */
async function countActive(userId) {
  const { rows } = await query(
    `SELECT COUNT(*)::int AS n FROM support_tickets
      WHERE user_id = $1 AND status IN ('open','answered')`,
    [userId],
  );
  return rows[0].n;
}

/** The request and its first message, together or not at all. */
async function createTicket({ userId, topic, subject, priority, diagnostics, message, attachmentId }) {
  return transaction(async (client) => {
    const { rows } = await client.query(
      `INSERT INTO support_tickets (user_id, topic, subject, priority, diagnostics)
       VALUES ($1, $2, $3, $4, $5)
       RETURNING *`,
      [userId, topic, subject, priority, diagnostics],
    );
    const ticket = rows[0];
    await client.query(
      `INSERT INTO support_messages (ticket_id, author_id, from_staff, body, attachment_id)
       VALUES ($1, $2, FALSE, $3, $4)`,
      [ticket.id, userId, message, attachmentId || null],
    );
    return ticket;
  });
}

/** One person's requests, latest activity first, with the last line said. */
async function listForUser(userId) {
  const { rows } = await query(
    `SELECT ${TICKET_COLUMNS},
            (SELECT body FROM support_messages m WHERE m.ticket_id = t.id
              ORDER BY m.created_at DESC LIMIT 1) AS last_message,
            (SELECT from_staff FROM support_messages m WHERE m.ticket_id = t.id
              ORDER BY m.created_at DESC LIMIT 1) AS last_from_staff
       FROM support_tickets t
      WHERE t.user_id = $1
      ORDER BY (t.status = 'resolved'), t.last_message_at DESC
      LIMIT 100`,
    [userId],
  );
  return rows;
}

async function findTicket(id) {
  const { rows } = await query(
    `SELECT ${TICKET_COLUMNS}, u.full_name AS user_name, u.email AS user_email,
            u.phone AS user_phone, u.role AS user_role
       FROM support_tickets t
       JOIN users u ON u.id = t.user_id
      WHERE t.id = $1`,
    [id],
  );
  return rows[0] || null;
}

async function messages(ticketId) {
  const { rows } = await query(
    `SELECT m.id, m.from_staff,
            CASE WHEN m.hidden_at IS NULL THEN m.body ELSE '' END AS body,
            m.attachment_id, m.hidden_at, m.created_at,
            CASE WHEN m.from_staff THEN 'Cropsify support' ELSE u.full_name END AS author_name
       FROM support_messages m
       LEFT JOIN users u ON u.id = m.author_id
      WHERE m.ticket_id = $1
      ORDER BY m.created_at`,
    [ticketId],
  );
  return rows;
}

/**
 * Add a line to the conversation and move the request on.
 *
 * A message from the user puts the request back with the team ('open') and
 * reopens it if it was resolved — the rating given for the old answer no longer
 * stands. A message from the team hands it back to the user ('answered').
 */
async function addMessage(ticketId, { authorId, fromStaff, body, attachmentId }) {
  return transaction(async (client) => {
    const { rows } = await client.query(
      `INSERT INTO support_messages (ticket_id, author_id, from_staff, body, attachment_id)
       VALUES ($1, $2, $3, $4, $5)
       RETURNING id, from_staff, body, attachment_id, created_at`,
      [ticketId, authorId, fromStaff, body, attachmentId || null],
    );
    const { rows: t } = await client.query(
      `UPDATE support_tickets SET
         status          = $2,
         resolved_at     = CASE WHEN $3::boolean THEN resolved_at ELSE NULL END,
         rating          = CASE WHEN $3::boolean THEN rating ELSE NULL END,
         rating_note     = CASE WHEN $3::boolean THEN rating_note ELSE NULL END,
         last_message_at = NOW(),
         updated_at      = NOW()
       WHERE id = $1
       RETURNING *`,
      [ticketId, fromStaff ? 'answered' : 'open', fromStaff],
    );
    return { message: rows[0], ticket: t[0] };
  });
}

async function resolve(ticketId) {
  const { rows } = await query(
    `UPDATE support_tickets
        SET status = 'resolved', resolved_at = NOW(), updated_at = NOW()
      WHERE id = $1 AND status <> 'resolved'
      RETURNING *`,
    [ticketId],
  );
  return rows[0] || null;
}

async function rate(ticketId, rating, note) {
  const { rows } = await query(
    `UPDATE support_tickets
        SET rating = $2, rating_note = $3, updated_at = NOW()
      WHERE id = $1 AND status = 'resolved'
      RETURNING *`,
    [ticketId, rating, note || null],
  );
  return rows[0] || null;
}

/** True when this attachment is on a request owned by [userId]. */
async function photoOwnedBy(attachmentId, userId) {
  const { rows } = await query(
    `SELECT 1 FROM support_messages m
       JOIN support_tickets t ON t.id = m.ticket_id
      WHERE m.attachment_id = $1 AND t.user_id = $2
      LIMIT 1`,
    [attachmentId, userId],
  );
  return rows.length > 0;
}

/** True when this attachment is on any support request at all. */
async function isSupportPhoto(attachmentId) {
  const { rows } = await query(
    'SELECT 1 FROM support_messages WHERE attachment_id = $1 LIMIT 1',
    [attachmentId],
  );
  return rows.length > 0;
}

// ---------------------------------------------------------------------------
// The admin's queue
// ---------------------------------------------------------------------------

/**
 * The queue: urgent first, then whoever has waited longest. `status` 'active'
 * means everything not yet resolved.
 */
async function queue({ status, priority, q, limit, offset }) {
  const params = [];
  const where = [];
  if (status === 'active') where.push("t.status IN ('open','answered')");
  else if (status) { params.push(status); where.push(`t.status = $${params.length}`); }
  if (priority) { params.push(priority); where.push(`t.priority = $${params.length}`); }
  if (q) {
    params.push(`%${q}%`);
    const like = `$${params.length}`;
    // "#1042" or "1042" finds the request by its number.
    params.push(q.replace(/^#/, ''));
    const ref = `$${params.length}`;
    where.push(`(t.subject ILIKE ${like} OR u.full_name ILIKE ${like} OR u.email ILIKE ${like}
                 OR t.ref::text = ${ref})`);
  }
  params.push(limit, offset);
  const { rows } = await query(
    `SELECT ${TICKET_COLUMNS}, u.full_name AS user_name, u.role AS user_role,
            COUNT(*) OVER()::int AS total
       FROM support_tickets t
       JOIN users u ON u.id = t.user_id
      ${where.length ? `WHERE ${where.join(' AND ')}` : ''}
      ORDER BY CASE t.status WHEN 'open' THEN 0 WHEN 'answered' THEN 1 ELSE 2 END,
               CASE t.priority WHEN 'urgent' THEN 0 WHEN 'medium' THEN 1 ELSE 2 END,
               t.last_message_at ASC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  return rows;
}

/** The figures on top of the queue — and the admin dashboard's KPI card. */
async function summary() {
  const { rows } = await query(
    `SELECT
       COUNT(*) FILTER (WHERE status = 'open')::int                        AS open,
       COUNT(*) FILTER (WHERE status = 'answered')::int                    AS answered,
       COUNT(*) FILTER (WHERE status = 'open' AND priority = 'urgent')::int AS urgent_open,
       ROUND(AVG(rating) FILTER (WHERE resolved_at > NOW() - INTERVAL '30 days'), 1) AS avg_rating,
       COUNT(rating) FILTER (WHERE resolved_at > NOW() - INTERVAL '30 days')::int   AS rated
     FROM support_tickets`,
  );
  return rows[0];
}

module.exports = {
  faqsForRole, allFaqs, insertFaq, updateFaq,
  countActive, createTicket, listForUser, findTicket, messages, addMessage, resolve, rate,
  photoOwnedBy, isSupportPhoto, queue, summary,
};
