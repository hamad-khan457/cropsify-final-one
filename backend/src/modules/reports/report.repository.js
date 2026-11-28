const { query } = require('../../config/database');

/**
 * The window every dataset is cut to. Dates are Pakistan dates: "1 to 7 March"
 * means midnight PKT on the 1st up to, not including, midnight PKT on the 8th,
 * and the bounds are applied in SQL so no row outside them is ever read.
 */
const IN_RANGE = (col) => `${col} >= ($1::date::timestamp AT TIME ZONE 'Asia/Karachi')
     AND ${col} <  (($2::date + 1)::timestamp AT TIME ZONE 'Asia/Karachi')`;

const DATASETS = {
  // CNIC is read in its stored (encrypted) form and masked by the service; the
  // clear value never reaches an export.
  users: `SELECT u.id, u.full_name, u.email, u.phone, u.cnic, u.role, u.is_active, u.is_verified,
                 u.created_at
          FROM users u
          WHERE ${IN_RANGE('u.created_at')}
          ORDER BY u.created_at`,
  finance: `SELECT e.id, e.submitted_at, p.name AS parcel_name, o.full_name AS owner_name,
                   e.category, e.amount_pkr, e.status, s.full_name AS submitted_by,
                   e.is_possible_duplicate, e.description
            FROM expenses e
            JOIN parcels p ON p.id = e.parcel_id
            JOIN users o ON o.id = p.owner_id
            LEFT JOIN users s ON s.id = e.submitted_by
            WHERE ${IN_RANGE('e.submitted_at')}
            ORDER BY e.submitted_at`,
  tasks: `SELECT t.id, t.created_at, t.title, p.name AS parcel_name, o.full_name AS owner_name,
                 m.full_name AS assigned_to, t.status, t.source, t.due_at, t.approved_at,
                 (t.escalated_at IS NOT NULL) AS escalated
          FROM tasks t
          JOIN parcels p ON p.id = t.parcel_id
          JOIN users o ON o.id = p.owner_id
          LEFT JOIN users m ON m.id = t.assigned_to
          WHERE ${IN_RANGE('t.created_at')}
          ORDER BY t.created_at`,
  // One row per Pakistan day in the window.
  kpis: `WITH days AS (
           SELECT d::date AS day FROM generate_series($1::date, $2::date, INTERVAL '1 day') d
         )
         SELECT days.day,
                (SELECT COUNT(*)::int FROM users u
                  WHERE (u.created_at AT TIME ZONE 'Asia/Karachi')::date = days.day) AS new_users,
                (SELECT COUNT(*)::int FROM tasks t
                  WHERE (t.created_at AT TIME ZONE 'Asia/Karachi')::date = days.day) AS tasks_created,
                (SELECT COUNT(*)::int FROM tasks t
                  WHERE (t.approved_at AT TIME ZONE 'Asia/Karachi')::date = days.day) AS tasks_approved,
                (SELECT COUNT(*)::int FROM tasks t
                  WHERE (t.escalated_at AT TIME ZONE 'Asia/Karachi')::date = days.day) AS tasks_escalated,
                (SELECT COUNT(*)::int FROM expenses e
                  WHERE (e.submitted_at AT TIME ZONE 'Asia/Karachi')::date = days.day) AS expenses_submitted,
                (SELECT COALESCE(SUM(e.amount_pkr), 0) FROM expenses e
                  WHERE e.status = 'approved'
                    AND (e.submitted_at AT TIME ZONE 'Asia/Karachi')::date = days.day) AS approved_spend_pkr
         FROM days
         ORDER BY days.day`,
};

async function rows(dataset, { from, to }) {
  const { rows: out } = await query(DATASETS[dataset], [from, to]);
  return out;
}

// ---------------------------------------------------------------------------
// Schedules
// ---------------------------------------------------------------------------

const SCHEDULE_COLUMNS = `s.id, s.dataset, s.format, s.frequency, s.recipients, s.is_active,
       s.next_due_at, s.last_sent_at, s.last_error, s.created_at, s.updated_at`;

async function insertSchedule(client, { dataset, format, frequency, recipients, nextDueAt, createdBy }) {
  const { rows: out } = await client.query(
    `INSERT INTO report_schedules AS s (dataset, format, frequency, recipients, next_due_at, created_by)
     VALUES ($1, $2, $3, $4, $5, $6)
     RETURNING ${SCHEDULE_COLUMNS}`,
    [dataset, format, frequency, recipients, nextDueAt, createdBy],
  );
  return out[0];
}

async function listSchedules() {
  const { rows: out } = await query(
    `SELECT ${SCHEDULE_COLUMNS}, u.email AS created_by_email
     FROM report_schedules s
     LEFT JOIN users u ON u.id = s.created_by
     ORDER BY s.is_active DESC, s.created_at DESC`,
  );
  return out;
}

async function disableSchedule(client, id) {
  const { rows: out } = await client.query(
    `UPDATE report_schedules AS s SET is_active = FALSE, updated_at = NOW()
      WHERE id = $1 AND is_active
      RETURNING ${SCHEDULE_COLUMNS}`,
    [id],
  );
  return out[0] || null;
}

async function findSchedule(id) {
  const { rows: out } = await query(`SELECT ${SCHEDULE_COLUMNS} FROM report_schedules s WHERE s.id = $1`, [id]);
  return out[0] || null;
}

async function dueSchedules(now, ids = null) {
  const { rows: out } = await query(
    `SELECT ${SCHEDULE_COLUMNS} FROM report_schedules s
     WHERE s.is_active AND s.next_due_at <= $1 AND ($2::uuid[] IS NULL OR s.id = ANY($2))
     ORDER BY s.next_due_at`,
    [now, ids],
  );
  return out;
}

/**
 * Move a schedule on to its next date — only while it is still due. The run
 * that wins this sends the report; a racing run finds it already moved into the
 * future, updates 0 rows and skips it. (Compared against "now", not the value
 * read earlier: a JS Date drops the microseconds Postgres stores, so an
 * equality test would never match a NOW()-written timestamp.)
 */
async function claimSchedule(id, now, nextDueAt) {
  const { rowCount } = await query(
    `UPDATE report_schedules SET next_due_at = $3, updated_at = NOW()
      WHERE id = $1 AND next_due_at <= $2 AND is_active`,
    [id, now, nextDueAt],
  );
  return rowCount === 1;
}

async function recordSend(id, error = null) {
  await query(
    `UPDATE report_schedules
        SET last_sent_at = CASE WHEN $2::text IS NULL THEN NOW() ELSE last_sent_at END,
            last_error = $2, updated_at = NOW()
      WHERE id = $1`,
    [id, error],
  );
}

module.exports = {
  DATASET_NAMES: Object.keys(DATASETS), rows,
  insertSchedule, listSchedules, disableSchedule, findSchedule, dueSchedules, claimSchedule, recordSend,
};
