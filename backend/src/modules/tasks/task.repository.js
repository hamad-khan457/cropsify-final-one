const { query, transaction } = require('../../config/database');

const TASK_COLUMNS = `id, parcel_id, created_by, assigned_to, title, instructions,
       success_criteria, priority, status, due_at, source, blocked_by,
       recurrence, recurrence_parent, escalated_at, submitted_at, approved_at,
       rejection_reason, scan_id, created_at, updated_at`;

/**
 * Alias every column, for queries that join tasks to itself (a task and the task
 * blocking it). Splitting on any whitespace after the comma, not on a literal
 * ', ': TASK_COLUMNS spans several lines, and a naive split leaves the first
 * column of each line unprefixed — which reads as ambiguous rather than failing
 * loudly, since the self-join makes both sides valid candidates.
 */
const prefixed = (alias) => TASK_COLUMNS
  .split(/,\s*/)
  .map((c) => c.trim())
  .filter(Boolean)
  .map((c) => `${alias}.${c}`)
  .join(', ');

// ---------------------------------------------------------------------------
// Tasks
// ---------------------------------------------------------------------------

/**
 * Create the task and its opening event together. The lifecycle log is the
 * evidence trail, so a task that exists without its "created" entry would be a
 * hole in it from the first second.
 */
async function create({ parcelId, createdBy, assignedTo, title, instructions, successCriteria,
                        priority, dueAt, source, blockedBy, recurrence, recurrenceParent,
                        scanId }) {
  return transaction(async (client) => {
    const { rows } = await client.query(
      `INSERT INTO tasks
         (parcel_id, created_by, assigned_to, title, instructions, success_criteria,
          priority, due_at, source, blocked_by, recurrence, recurrence_parent, scan_id)
       VALUES ($1,$2,$3,$4,$5,$6,COALESCE($7,'medium'),$8,COALESCE($9,'landowner'),$10,
               COALESCE($11,'none'),$12,$13)
       RETURNING ${TASK_COLUMNS}`,
      [parcelId, createdBy, assignedTo ?? null, title, instructions ?? null,
       successCriteria ?? null, priority ?? null, dueAt ?? null, source ?? null,
       blockedBy ?? null, recurrence ?? null, recurrenceParent ?? null, scanId ?? null],
    );
    const task = rows[0];
    await client.query(
      `INSERT INTO task_events (task_id, actor_id, action, to_status, note)
       VALUES ($1,$2,'created',$3,$4)`,
      [task.id, createdBy, task.status, assignedTo ? 'Assigned on creation' : null],
    );
    return task;
  });
}

async function findById(id) {
  const { rows } = await query(`SELECT ${TASK_COLUMNS} FROM tasks WHERE id = $1`, [id]);
  return rows[0] || null;
}

/**
 * A task with everything the detail screen needs, in one round trip.
 * The aggregates are subqueries rather than joins: three independent one-to-many
 * relationships joined together would multiply rows before they were collected.
 */
async function findByIdDetailed(id) {
  const { rows } = await query(
    `SELECT ${prefixed('t')},
            p.name AS parcel_name,
            assignee.full_name AS assignee_name,
            creator.full_name  AS creator_name,
            blocker.title      AS blocked_by_title,
            blocker.status     AS blocked_by_status,
            COALESCE((SELECT json_agg(s ORDER BY s.sort_order, s.created_at)
                      FROM (SELECT s.*, w.full_name AS assigned_worker_name
                            FROM subtasks s
                            LEFT JOIN users w ON w.id = s.assigned_worker_id
                            WHERE s.task_id = t.id) s), '[]') AS subtasks,
            COALESCE((SELECT json_agg(e ORDER BY e.created_at)
                      FROM task_events e WHERE e.task_id = t.id), '[]') AS events,
            COALESCE((SELECT json_agg(json_build_object(
                        'id', a.id, 'mime_type', a.mime_type, 'size_bytes', a.size_bytes,
                        'original_name', a.original_name, 'client_lat', a.client_lat,
                        'client_lng', a.client_lng, 'client_captured_at', a.client_captured_at,
                        'created_at', a.created_at) ORDER BY a.created_at)
                      FROM task_attachments ta
                      JOIN attachments a ON a.id = ta.attachment_id
                      WHERE ta.task_id = t.id), '[]') AS attachments
     FROM tasks t
     JOIN parcels p          ON p.id = t.parcel_id
     LEFT JOIN users assignee ON assignee.id = t.assigned_to
     LEFT JOIN users creator  ON creator.id = t.created_by
     LEFT JOIN tasks blocker  ON blocker.id = t.blocked_by
     WHERE t.id = $1`,
    [id],
  );
  return rows[0] || null;
}

/**
 * Tasks across every parcel the caller can reach. `parcelIds` comes from
 * parcel.access, so scoping is decided there rather than re-derived here.
 */
async function findForParcels(parcelIds, { status, assignedTo, parcelId, overdue,
                                           limit = 50, offset = 0 } = {}) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT ${prefixed('t')},
            p.name AS parcel_name,
            u.full_name AS assignee_name,
            (SELECT COUNT(*)::int FROM subtasks s WHERE s.task_id = t.id) AS subtask_count,
            (SELECT COUNT(*)::int FROM subtasks s WHERE s.task_id = t.id AND s.is_done)
              AS subtasks_done
     FROM tasks t
     JOIN parcels p    ON p.id = t.parcel_id
     LEFT JOIN users u ON u.id = t.assigned_to
     WHERE t.parcel_id = ANY($1::uuid[])
       AND ($2::text[] IS NULL OR t.status = ANY($2))
       AND ($3::uuid IS NULL OR t.assigned_to = $3)
       AND ($4::uuid IS NULL OR t.parcel_id = $4)
       AND ($5::boolean IS NOT TRUE OR
            (t.due_at < NOW() AND t.status IN ('pending','in_progress','needs_redo')))
     ORDER BY
       -- Overdue first, then by urgency, then by how soon it is due.
       (t.due_at < NOW() AND t.status IN ('pending','in_progress','needs_redo')) DESC,
       CASE t.priority WHEN 'high' THEN 1 WHEN 'medium' THEN 2 ELSE 3 END,
       t.due_at NULLS LAST, t.created_at DESC
     LIMIT $6 OFFSET $7`,
    [parcelIds, status ?? null, assignedTo ?? null, parcelId ?? null, overdue ?? null,
     limit, offset],
  );
  return rows;
}

/**
 * Apply a status change and record it in the same transaction.
 *
 * `expectedStatus` makes this a compare-and-set: two approvals arriving together
 * cannot both take effect, and the loser is told the task moved rather than
 * silently overwriting the winner.
 */
async function applyStatus(id, expectedStatus, nextStatus, { actorId, action, note, stamps = {} }) {
  return transaction(async (client) => {
    const setStamps = Object.entries(stamps)
      .map(([column, value]) => `${column} = ${value === 'NOW' ? 'NOW()' : 'NULL'}`)
      .join(', ');

    const { rows } = await client.query(
      `UPDATE tasks
       SET status = $3, updated_at = NOW()${setStamps ? ', ' + setStamps : ''}
           ${note !== undefined && action === 'rejected' ? ', rejection_reason = $4' : ''}
       WHERE id = $1 AND status = $2
       RETURNING ${TASK_COLUMNS}`,
      action === 'rejected' ? [id, expectedStatus, nextStatus, note]
                            : [id, expectedStatus, nextStatus],
    );
    if (!rows[0]) return null;

    await client.query(
      `INSERT INTO task_events (task_id, actor_id, action, from_status, to_status, note)
       VALUES ($1,$2,$3,$4,$5,$6)`,
      [id, actorId, action, expectedStatus, nextStatus, note ?? null],
    );
    return rows[0];
  });
}

async function updateFields(id, { title, instructions, successCriteria, priority, dueAt, assignedTo }) {
  const { rows } = await query(
    `UPDATE tasks SET
       title            = COALESCE($2, title),
       instructions     = COALESCE($3, instructions),
       success_criteria = COALESCE($4, success_criteria),
       priority         = COALESCE($5, priority),
       due_at           = COALESCE($6, due_at),
       assigned_to      = COALESCE($7, assigned_to),
       updated_at       = NOW()
     WHERE id = $1
     RETURNING ${TASK_COLUMNS}`,
    [id, title ?? null, instructions ?? null, successCriteria ?? null,
     priority ?? null, dueAt ?? null, assignedTo ?? null],
  );
  return rows[0] || null;
}

function addEvent(taskId, { actorId, action, fromStatus, toStatus, note }) {
  return query(
    `INSERT INTO task_events (task_id, actor_id, action, from_status, to_status, note)
     VALUES ($1,$2,$3,$4,$5,$6) RETURNING id`,
    [taskId, actorId ?? null, action, fromStatus ?? null, toStatus ?? null, note ?? null],
  );
}

// ---------------------------------------------------------------------------
// Subtasks
// ---------------------------------------------------------------------------

async function addSubtask(taskId, { title, details, assignedWorkerId, sortOrder }) {
  const { rows } = await query(
    `INSERT INTO subtasks (task_id, title, details, assigned_worker_id, sort_order)
     VALUES ($1,$2,$3,$4,COALESCE($5, (SELECT COUNT(*) FROM subtasks WHERE task_id = $1)))
     RETURNING id, task_id, title, details, assigned_worker_id, is_done, done_at, sort_order, created_at`,
    [taskId, title, details ?? null, assignedWorkerId ?? null, sortOrder ?? null],
  );
  return rows[0];
}

/**
 * The jobs assigned to one worker login, with enough of the parent task to show
 * them on their own — a worker has no parcel access to fetch the task itself.
 *
 * `navigate_url` is the parent task's Google Maps link (a satellite zone's,
 * M3 FE-4) and nothing else of its text: the job a manager hands out from an
 * investigation is "go and look at this patch", and without the link the worker
 * would have to ask where it is.
 */
/**
 * A worker's own jobs, or one of them ([subtaskId]). Carries the step and
 * photo state the worker's screen needs (FR5.18, FR5.20); the steps themselves
 * are derived from `details` by the service.
 */
async function findSubtasksForWorker(workerUserId, subtaskId = null) {
  const { rows } = await query(
    `SELECT s.id, s.task_id, s.title, s.details, s.is_done, s.done_at, s.created_at,
            s.steps_done, (s.proof_attachment_id IS NOT NULL) AS has_proof, s.proof_attachment_id,
            s.proof_within_parcel,
            t.title AS task_title, t.priority, t.due_at, t.status AS task_status,
            substring(t.instructions FROM 'https://www\\.google\\.com/maps/\\S+') AS navigate_url,
            p.name AS parcel_name
     FROM subtasks s
     JOIN tasks t   ON t.id = s.task_id
     JOIN parcels p ON p.id = t.parcel_id
     WHERE s.assigned_worker_id = $1 AND p.is_active AND t.status <> 'cancelled'
       AND ($2::uuid IS NULL OR s.id = $2)
     ORDER BY s.is_done, t.due_at NULLS LAST, s.created_at DESC
     LIMIT 200`,
    [workerUserId, subtaskId],
  );
  return rows;
}

async function findSubtaskById(id) {
  const { rows } = await query(
    `SELECT s.*, t.parcel_id, t.assigned_to AS task_assignee, t.status AS task_status
     FROM subtasks s JOIN tasks t ON t.id = s.task_id
     WHERE s.id = $1`,
    [id],
  );
  return rows[0] || null;
}

async function updateSubtask(id, { title, details, assignedWorkerId, isDone }) {
  const { rows } = await query(
    `UPDATE subtasks SET
       title              = COALESCE($2, title),
       details            = COALESCE($3, details),
       assigned_worker_id = COALESCE($4, assigned_worker_id),
       is_done            = COALESCE($5, is_done),
       -- Stamped when it flips to done, cleared when it flips back, untouched otherwise.
       done_at            = CASE WHEN $5 IS NULL THEN done_at
                                 WHEN $5 THEN COALESCE(done_at, NOW())
                                 ELSE NULL END
     WHERE id = $1
     RETURNING id, task_id, title, details, assigned_worker_id, is_done, done_at, sort_order, created_at`,
    [id, title ?? null, details ?? null, assignedWorkerId ?? null,
     isDone === undefined ? null : isDone],
  );
  return rows[0] || null;
}

/**
 * Tick step [step] of a job — only when it is the next one and the job is not
 * already done. The condition is in the UPDATE, so two taps (or a retried
 * request) cannot skip a step. False when nothing changed.
 */
async function advanceSubtaskStep(id, step) {
  const { rowCount } = await query(
    `UPDATE subtasks SET steps_done = $2
     WHERE id = $1 AND steps_done = $2 - 1 AND NOT is_done`,
    [id, step],
  );
  return rowCount === 1;
}

/**
 * Where a proof photo was taken, against the parcel: inside (true), outside
 * (false), or not checkable (null — the photo or the parcel has no location).
 */
async function proofLocation(attachmentId, parcelId, toleranceMetres) {
  const { rows } = await query(
    `SELECT a.client_lat, a.client_lng,
            CASE WHEN p.boundary IS NULL OR a.client_point IS NULL THEN NULL
                 ELSE ST_DWithin(p.boundary::geography, a.client_point::geography, $3::float8)
            END AS within
     FROM attachments a, parcels p
     WHERE a.id = $1 AND p.id = $2`,
    [attachmentId, parcelId, toleranceMetres],
  );
  return rows[0] || null;
}

/**
 * The worker's photo of the finished job: on the job, linked to the task as
 * proof (so the landowner and manager see it), and in the task's history — all
 * three or none.
 */
async function recordJobProof({ subtaskId, taskId, attachmentId, within, workerId, note }) {
  await transaction(async (client) => {
    await client.query(
      'UPDATE subtasks SET proof_attachment_id = $2, proof_within_parcel = $3 WHERE id = $1',
      [subtaskId, attachmentId, within],
    );
    await client.query(
      `INSERT INTO task_attachments (task_id, attachment_id, added_by)
       VALUES ($1, $2, $3) ON CONFLICT (task_id, attachment_id) DO NOTHING`,
      [taskId, attachmentId, workerId],
    );
    await client.query(
      `INSERT INTO task_events (task_id, actor_id, action, note) VALUES ($1, $2, 'proof_added', $3)`,
      [taskId, workerId, note],
    );
  });
}

/** Who to tell that a worker finished a job, and the names to tell them with. */
async function jobCompletionContext(subtaskId) {
  const { rows } = await query(
    `SELECT s.title, s.task_id, s.proof_within_parcel, t.assigned_to AS manager_id,
            p.owner_id, p.name AS parcel_name, w.full_name AS worker_name, w.id AS worker_id
     FROM subtasks s
     JOIN tasks t   ON t.id = s.task_id
     JOIN parcels p ON p.id = t.parcel_id
     LEFT JOIN users w ON w.id = s.assigned_worker_id
     WHERE s.id = $1`,
    [subtaskId],
  );
  return rows[0] || null;
}

async function deleteSubtask(id) {
  const { rows } = await query('DELETE FROM subtasks WHERE id = $1 RETURNING id', [id]);
  return rows[0] || null;
}

// ---------------------------------------------------------------------------
// Attachments
// ---------------------------------------------------------------------------

async function attachProof(taskId, attachmentId, addedBy) {
  const { rows } = await query(
    `INSERT INTO task_attachments (task_id, attachment_id, added_by)
     VALUES ($1,$2,$3)
     ON CONFLICT (task_id, attachment_id) DO NOTHING
     RETURNING task_id, attachment_id, created_at`,
    [taskId, attachmentId, addedBy],
  );
  return rows[0] || null;
}

/** Unlink a proof photo from a task; the row says who added it, or null if it was not there. */
async function detachProof(taskId, attachmentId) {
  const { rows } = await query(
    `DELETE FROM task_attachments WHERE task_id = $1 AND attachment_id = $2
     RETURNING attachment_id, added_by`,
    [taskId, attachmentId],
  );
  return rows[0] || null;
}

/** Parcels of the tasks a proof photo is attached to — who may see it follows from these. */
async function parcelsForProof(attachmentId) {
  const { rows } = await query(
    `SELECT DISTINCT t.parcel_id FROM task_attachments ta
     JOIN tasks t ON t.id = ta.task_id WHERE ta.attachment_id = $1`,
    [attachmentId],
  );
  return rows.map((r) => r.parcel_id);
}

/**
 * Whether anything has been done on a task: a photo, a ticked subtask, or a
 * submission (`submitted_at` is cleared on rejection, so the events say it).
 * A task with none of these is only an instruction and may be deleted outright.
 */
async function hasRecordedWork(taskId) {
  const { rows } = await query(
    `SELECT EXISTS (SELECT 1 FROM task_attachments WHERE task_id = $1)
         OR EXISTS (SELECT 1 FROM subtasks WHERE task_id = $1 AND is_done)
         OR EXISTS (SELECT 1 FROM task_events WHERE task_id = $1
                    AND action IN ('submitted', 'approved', 'rejected', 'subtask_completed'))
       AS worked`,
    [taskId],
  );
  return rows[0].worked;
}

async function deleteTask(id) {
  const { rows } = await query('DELETE FROM tasks WHERE id = $1 RETURNING id', [id]);
  return rows[0] || null;
}

async function countProof(taskId) {
  const { rows } = await query(
    'SELECT COUNT(*)::int AS count FROM task_attachments WHERE task_id = $1', [taskId],
  );
  return rows[0].count;
}

/** Attachment ids on a task — used to widen attachment read access to the parcel. */
async function proofAttachmentIds(taskId) {
  const { rows } = await query(
    'SELECT attachment_id FROM task_attachments WHERE task_id = $1', [taskId],
  );
  return rows.map((r) => r.attachment_id);
}

// ---------------------------------------------------------------------------
// Reports and jobs
// ---------------------------------------------------------------------------

async function report(parcelIds, { parcelId, from, to } = {}) {
  if (!parcelIds.length) return null;
  const { rows } = await query(
    `SELECT COUNT(*)::int AS total,
            COUNT(*) FILTER (WHERE status = 'approved')::int AS approved,
            COUNT(*) FILTER (WHERE status = 'cancelled')::int AS cancelled,
            -- Finished by the manager, waiting for the landowner's review.
            COUNT(*) FILTER (WHERE status IN ('done','pending_review'))::int AS in_review,
            COUNT(*) FILTER (WHERE due_at < NOW()
                             AND status IN ('pending','in_progress','needs_redo'))::int AS overdue,
            COUNT(*) FILTER (WHERE escalated_at IS NOT NULL)::int AS escalated,
            -- Average calendar hours from creation to approval, for approved work only.
            ROUND(AVG(EXTRACT(EPOCH FROM (approved_at - created_at)) / 3600.0)
                  FILTER (WHERE approved_at IS NOT NULL)::numeric, 1) AS avg_hours_to_approve
     FROM tasks
     WHERE parcel_id = ANY($1::uuid[])
       AND ($2::uuid IS NULL OR parcel_id = $2)
       AND ($3::timestamptz IS NULL OR created_at >= $3)
       AND ($4::timestamptz IS NULL OR created_at <= $4)`,
    [parcelIds, parcelId ?? null, from ?? null, to ?? null],
  );
  const scope = `parcel_id = ANY($1::uuid[])
       AND ($2::uuid IS NULL OR parcel_id = $2)
       AND ($3::timestamptz IS NULL OR created_at >= $3)
       AND ($4::timestamptz IS NULL OR created_at <= $4)`;
  const params = [parcelIds, parcelId ?? null, from ?? null, to ?? null];

  // FE-9's "frequently delayed task types": tasks have no type column, so the
  // title is the honest grouping, as in the admin's insights (FR10.3) - and only
  // where the same wording recurs, with its count, so one late task is not a pattern.
  const { rows: delayed } = await query(
    `SELECT lower(trim(title)) AS title,
            COUNT(*)::int AS total,
            COUNT(*) FILTER (WHERE escalated_at IS NOT NULL)::int AS escalated,
            ROUND(AVG(EXTRACT(EPOCH FROM (approved_at - created_at)) / 3600.0)
                  FILTER (WHERE approved_at IS NOT NULL)::numeric, 1) AS avg_hours
     FROM tasks
     WHERE ${scope}
     GROUP BY lower(trim(title))
     HAVING COUNT(*) > 1
     ORDER BY COUNT(*) FILTER (WHERE escalated_at IS NOT NULL) DESC,
              AVG(EXTRACT(EPOCH FROM (approved_at - created_at))) DESC NULLS LAST
     LIMIT 5`,
    params,
  );
  // Who raised the work: the landowner, the manager, or one of the system's agents.
  const { rows: bySource } = await query(
    `SELECT source, COUNT(*)::int AS total,
            COUNT(*) FILTER (WHERE status = 'approved')::int AS approved
     FROM tasks WHERE ${scope}
     GROUP BY source ORDER BY COUNT(*) DESC`,
    params,
  );
  return { ...rows[0], mostDelayed: delayed, bySource };
}

/** What a manager's score needs from this module (Phase 1 left these unmeasured). */
async function managerStats(managerId, { parcelId } = {}) {
  const { rows } = await query(
    `SELECT COUNT(*)::int AS total,
            COUNT(*) FILTER (WHERE status = 'approved')::int AS approved,
            COUNT(*) FILTER (WHERE status IN ('approved','pending_review','done'))::int AS finished,
            COUNT(*) FILTER (WHERE approved_at IS NOT NULL
                             AND (due_at IS NULL OR approved_at <= due_at))::int AS on_time,
            COUNT(*) FILTER (WHERE escalated_at IS NOT NULL)::int AS escalated
     FROM tasks
     WHERE assigned_to = $1 AND ($2::uuid IS NULL OR parcel_id = $2)`,
    [managerId, parcelId ?? null],
  );
  return rows[0];
}

/** Overdue, still live, not yet flagged. The escalation job's working set. */
async function findEscalatable(graceHours) {
  const { rows } = await query(
    `SELECT ${TASK_COLUMNS} FROM tasks
     WHERE escalated_at IS NULL
       AND due_at IS NOT NULL
       AND due_at < NOW() - ($1 || ' hours')::interval
       AND status IN ('pending','in_progress','needs_redo')`,
    [String(graceHours)],
  );
  return rows;
}

async function markEscalated(id) {
  const { rows } = await query(
    `UPDATE tasks SET escalated_at = NOW(), updated_at = NOW()
     WHERE id = $1 AND escalated_at IS NULL
     RETURNING ${TASK_COLUMNS}`,
    [id],
  );
  return rows[0] || null;
}

/**
 * Recurring tasks that have finished and have no successor yet.
 * The NOT EXISTS is what makes the job idempotent: running it twice in one minute
 * must not produce two copies of tomorrow's irrigation.
 */
async function findDueForRecurrence() {
  const { rows } = await query(
    `SELECT ${TASK_COLUMNS} FROM tasks t
     WHERE t.recurrence <> 'none'
       AND t.status IN ('approved','cancelled')
       AND NOT EXISTS (SELECT 1 FROM tasks n WHERE n.recurrence_parent = t.id)`,
  );
  return rows;
}

// ---------------------------------------------------------------------------
// Templates
// ---------------------------------------------------------------------------

async function createTemplate(ownerId, { title, instructions, successCriteria, priority }) {
  const { rows } = await query(
    `INSERT INTO task_templates (owner_id, title, instructions, success_criteria, priority)
     VALUES ($1,$2,$3,$4,COALESCE($5,'medium'))
     RETURNING id, owner_id, title, instructions, success_criteria, priority, created_at`,
    [ownerId, title, instructions ?? null, successCriteria ?? null, priority ?? null],
  );
  return rows[0];
}

async function listTemplates(ownerId) {
  const { rows } = await query(
    `SELECT id, owner_id, title, instructions, success_criteria, priority, created_at
     FROM task_templates WHERE owner_id = $1 ORDER BY created_at DESC`,
    [ownerId],
  );
  return rows;
}

async function deleteTemplate(id, ownerId) {
  const { rows } = await query(
    'DELETE FROM task_templates WHERE id = $1 AND owner_id = $2 RETURNING id', [id, ownerId],
  );
  return rows[0] || null;
}

// ---------------------------------------------------------------------------
// Comments (M5 FE-3)
// ---------------------------------------------------------------------------

const COMMENT_COLUMNS = `c.id, c.task_id, c.author_id, u.full_name AS author_name, u.role AS author_role,
  CASE WHEN c.hidden_at IS NULL THEN c.body END AS body, c.hidden_at, c.created_at`;

async function listComments(taskId) {
  const { rows } = await query(
    `SELECT ${COMMENT_COLUMNS}
       FROM task_comments c LEFT JOIN users u ON u.id = c.author_id
      WHERE c.task_id = $1 ORDER BY c.created_at, c.id`,
    [taskId],
  );
  return rows;
}

async function addComment(taskId, authorId, body) {
  const { rows } = await query(
    `WITH c AS (
       INSERT INTO task_comments (task_id, author_id, body) VALUES ($1, $2, $3)
       RETURNING id, task_id, author_id, body, hidden_at, created_at
     )
     SELECT c.id, c.task_id, c.author_id, u.full_name AS author_name, u.role AS author_role,
            c.body, c.hidden_at, c.created_at
       FROM c LEFT JOIN users u ON u.id = c.author_id`,
    [taskId, authorId, body],
  );
  return rows[0];
}

module.exports = {
  listComments, addComment,
  create, findById, findByIdDetailed, findForParcels, applyStatus, updateFields, addEvent,
  addSubtask, findSubtaskById, findSubtasksForWorker, updateSubtask, deleteSubtask,
  advanceSubtaskStep, proofLocation, recordJobProof, jobCompletionContext,
  attachProof, countProof, proofAttachmentIds, detachProof, parcelsForProof,
  hasRecordedWork, deleteTask,
  report, managerStats, findEscalatable, markEscalated, findDueForRecurrence,
  createTemplate, listTemplates, deleteTemplate,
  TASK_COLUMNS,
};
