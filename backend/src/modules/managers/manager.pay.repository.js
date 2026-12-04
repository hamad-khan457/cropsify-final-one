/**
 * Manager salary: the admin's scale, salary history per assignment, payments,
 * and the arithmetic that turns them into earned / paid / owed.
 *
 * Every function that takes `client` runs inside the caller's transaction; the
 * default is the pool, for plain reads.
 *
 * A day's salary is earned once the day is over: an assignment earns for every
 * Pakistani calendar day from its start up to, but not including, today (or the
 * day it was revoked). So a manager assigned by mistake and removed the same day
 * is owed nothing, and "owed now" never includes a day still being worked.
 */
const { query } = require('../../config/database');

const pool = { query };
const KARACHI_DAY = (ts) => `(${ts} AT TIME ZONE 'Asia/Karachi')::date`;

const RATE_COLUMNS = `id, assignment_id, monthly_salary_pkr, basis, area_acres, scale_id,
       effective_from, set_by, reason, created_at`;
const PAYMENT_COLUMNS = `id, assignment_id, parcel_id, manager_id, amount_pkr, paid_on, method, note,
       receipt_attachment_id, is_settlement, recorded_by, created_at, voided_at, voided_by, void_reason,
       transfer_id`;

// ---------------------------------------------------------------------------
// Scale
// ---------------------------------------------------------------------------

async function currentScale(client = pool) {
  const { rows } = await client.query(
    `SELECT id, bands, effective_from, created_by, note, created_at
     FROM manager_salary_scales ORDER BY created_at DESC, id DESC LIMIT 1`,
  );
  return rows[0] || null;
}

async function listScales({ limit = 20 } = {}) {
  const { rows } = await query(
    `SELECT s.id, s.bands, s.effective_from, s.created_by, s.note, s.created_at,
            u.full_name AS created_by_name
     FROM manager_salary_scales s
     LEFT JOIN users u ON u.id = s.created_by
     ORDER BY s.created_at DESC, s.id DESC LIMIT $1`,
    [limit],
  );
  return rows;
}

async function insertScale(client, { bands, createdBy, note }) {
  const { rows } = await client.query(
    `INSERT INTO manager_salary_scales (bands, effective_from, created_by, note)
     VALUES ($1::jsonb, ${KARACHI_DAY('NOW()')}, $2, $3)
     RETURNING id, bands, effective_from, created_by, note, created_at`,
    [JSON.stringify(bands), createdBy, note],
  );
  return rows[0];
}

/**
 * Live assignments whose salary still follows the scale (their latest rate has
 * basis 'scale'), with their parcel's measured area. A landowner's adjustment
 * takes an assignment off the scale until they set it back.
 */
async function scaleFollowingAssignments(client) {
  const { rows } = await client.query(
    `SELECT pm.id AS assignment_id, pm.manager_id, pm.parcel_id, p.name AS parcel_name,
            p.area_acres, r.monthly_salary_pkr AS current_salary
     FROM parcel_managers pm
     JOIN parcels p ON p.id = pm.parcel_id
     JOIN LATERAL (
       SELECT basis, monthly_salary_pkr FROM manager_salary_rates
       WHERE assignment_id = pm.id
       ORDER BY effective_from DESC, created_at DESC LIMIT 1
     ) r ON TRUE
     WHERE pm.is_active AND r.basis = 'scale'`,
  );
  return rows;
}

// ---------------------------------------------------------------------------
// Rates
// ---------------------------------------------------------------------------

/** effective_from defaults to today in Pakistan. */
async function insertRate(client, { assignmentId, monthlySalaryPkr, basis, areaAcres, scaleId,
                                    setBy, reason, effectiveFrom }) {
  const { rows } = await client.query(
    `INSERT INTO manager_salary_rates
       (assignment_id, monthly_salary_pkr, basis, area_acres, scale_id, effective_from, set_by, reason)
     VALUES ($1,$2,$3,$4,$5, COALESCE($6::date, ${KARACHI_DAY('NOW()')}), $7, $8)
     RETURNING ${RATE_COLUMNS}`,
    [assignmentId, monthlySalaryPkr, basis, areaAcres ?? null, scaleId ?? null,
     effectiveFrom ?? null, setBy ?? null, reason ?? null],
  );
  return rows[0];
}

async function listRates(assignmentId, client = pool) {
  const { rows } = await client.query(
    `SELECT r.${RATE_COLUMNS.split(', ').join(', r.')}, u.full_name AS set_by_name
     FROM manager_salary_rates r
     LEFT JOIN users u ON u.id = r.set_by
     WHERE r.assignment_id = $1
     ORDER BY r.effective_from DESC, r.created_at DESC`,
    [assignmentId],
  );
  return rows;
}

// ---------------------------------------------------------------------------
// Salary proposals — a landowner's change, waiting for the manager's answer
// ---------------------------------------------------------------------------

const PROPOSAL_COLUMNS = `id, assignment_id, monthly_salary_pkr, basis, area_acres, scale_id, reason,
       status, proposed_by, created_at, responded_at, response_note, rate_id`;

/** The one pending proposal on an assignment, if any. `lock` takes a row lock. */
async function pendingProposal(assignmentId, client = pool, { lock = false } = {}) {
  const { rows } = await client.query(
    `SELECT ${PROPOSAL_COLUMNS} FROM manager_salary_proposals
     WHERE assignment_id = $1 AND status = 'pending'
     ${lock ? 'FOR UPDATE' : ''}`,
    [assignmentId],
  );
  return rows[0] || null;
}

/** The most recent proposal that was answered or withdrawn — "declined yesterday" on the screen. */
async function lastClosedProposal(assignmentId, client = pool) {
  const { rows } = await client.query(
    `SELECT ${PROPOSAL_COLUMNS} FROM manager_salary_proposals
     WHERE assignment_id = $1 AND status <> 'pending'
     ORDER BY COALESCE(responded_at, created_at) DESC LIMIT 1`,
    [assignmentId],
  );
  return rows[0] || null;
}

async function insertProposal(client, { assignmentId, monthlySalaryPkr, basis, areaAcres, scaleId,
                                        reason, proposedBy }) {
  const { rows } = await client.query(
    `INSERT INTO manager_salary_proposals
       (assignment_id, monthly_salary_pkr, basis, area_acres, scale_id, reason, proposed_by)
     VALUES ($1,$2,$3,$4,$5,$6,$7)
     RETURNING ${PROPOSAL_COLUMNS}`,
    [assignmentId, monthlySalaryPkr, basis, areaAcres ?? null, scaleId ?? null, reason ?? null,
     proposedBy ?? null],
  );
  return rows[0];
}

/** Close a pending proposal: accepted (with the rate it wrote), declined or withdrawn. */
async function closeProposal(client, proposalId, { status, responseNote, rateId }) {
  const { rows } = await client.query(
    `UPDATE manager_salary_proposals
     SET status = $2, responded_at = NOW(), response_note = $3, rate_id = $4
     WHERE id = $1 AND status = 'pending'
     RETURNING ${PROPOSAL_COLUMNS}`,
    [proposalId, status, responseNote ?? null, rateId ?? null],
  );
  return rows[0] || null;
}

// ---------------------------------------------------------------------------
// Assignment context
// ---------------------------------------------------------------------------

/** The assignment with what the pay screen needs around it. `lock` takes a row lock. */
async function assignmentForPay(assignmentId, client = pool, { lock = false } = {}) {
  const { rows } = await client.query(
    `SELECT pm.id, pm.parcel_id, pm.manager_id, pm.is_active, pm.assigned_at, pm.revoked_at,
            ${KARACHI_DAY('pm.assigned_at')} AS start_day,
            p.name AS parcel_name, p.area_acres, p.owner_id,
            u.full_name AS manager_name, u.phone AS manager_phone
     FROM parcel_managers pm
     JOIN parcels p ON p.id = pm.parcel_id
     JOIN users u   ON u.id = pm.manager_id
     WHERE pm.id = $1
     ${lock ? 'FOR UPDATE OF pm' : ''}`,
    [assignmentId],
  );
  return rows[0] || null;
}

async function assignmentsOfManager(managerId) {
  const { rows } = await query(
    `SELECT id FROM parcel_managers WHERE manager_id = $1
     ORDER BY is_active DESC, assigned_at DESC`,
    [managerId],
  );
  return rows.map((r) => r.id);
}

// ---------------------------------------------------------------------------
// The arithmetic
// ---------------------------------------------------------------------------

/**
 * Earned, month by month: each completed day earns the salary in force that day
 * divided by the number of days in its month, so a whole month earns exactly the
 * monthly salary and a part month earns its share. Days before any salary was
 * set earn nothing.
 */
async function earnedByMonth(assignmentId, client = pool) {
  const { rows } = await client.query(
    `WITH a AS (
       SELECT ${KARACHI_DAY('assigned_at')} AS first_day,
              ${KARACHI_DAY('COALESCE(revoked_at, NOW())')} AS stop_day
       FROM parcel_managers WHERE id = $1
     ), days AS (
       SELECT gs::date AS d
       FROM a, generate_series(a.first_day, a.stop_day - 1, interval '1 day') gs
     ), priced AS (
       SELECT d,
              (SELECT r.monthly_salary_pkr FROM manager_salary_rates r
                WHERE r.assignment_id = $1 AND r.effective_from <= d
                ORDER BY r.effective_from DESC, r.created_at DESC LIMIT 1) AS monthly
       FROM days
     )
     SELECT to_char(date_trunc('month', d), 'YYYY-MM') AS month,
            COUNT(*)::int AS days,
            COUNT(monthly)::int AS salaried_days,
            ROUND(COALESCE(SUM(monthly / EXTRACT(DAY FROM
                    date_trunc('month', d) + interval '1 month' - interval '1 day')), 0)::numeric, 2)
              AS earned_pkr
     FROM priced
     GROUP BY 1 ORDER BY 1`,
    [assignmentId],
  );
  return rows;
}

async function paidTotal(assignmentId, client = pool) {
  const { rows } = await client.query(
    `SELECT COALESCE(SUM(amount_pkr), 0)::numeric AS paid
     FROM manager_payments WHERE assignment_id = $1 AND voided_at IS NULL`,
    [assignmentId],
  );
  return Number(rows[0].paid);
}

/** { earned, paid, owed, months } — rounded to the paisa, owed never below zero. */
async function balance(assignmentId, client = pool) {
  const [months, paid] = await Promise.all([
    earnedByMonth(assignmentId, client),
    paidTotal(assignmentId, client),
  ]);
  const earned = Math.round(months.reduce((s, m) => s + Number(m.earned_pkr), 0) * 100) / 100;
  const owed = Math.max(0, Math.round((earned - paid) * 100) / 100);
  return { earned, paid, owed, months };
}

// ---------------------------------------------------------------------------
// Payments
// ---------------------------------------------------------------------------

async function insertPayment(client, { assignmentId, parcelId, managerId, amountPkr, paidOn, method,
                                       note, receiptAttachmentId, isSettlement = false, recordedBy,
                                       transferId = null }) {
  const { rows } = await client.query(
    `INSERT INTO manager_payments
       (assignment_id, parcel_id, manager_id, amount_pkr, paid_on, method, note,
        receipt_attachment_id, is_settlement, recorded_by, transfer_id)
     VALUES ($1,$2,$3,$4, COALESCE($5::date, ${KARACHI_DAY('NOW()')}), $6,$7,$8,$9,$10,$11)
     RETURNING ${PAYMENT_COLUMNS}`,
    [assignmentId, parcelId, managerId, amountPkr, paidOn ?? null, method, note ?? null,
     receiptAttachmentId ?? null, isSettlement, recordedBy, transferId],
  );
  return rows[0];
}

async function listPayments(assignmentId, client = pool) {
  const { rows } = await client.query(
    `SELECT ${PAYMENT_COLUMNS} FROM manager_payments
     WHERE assignment_id = $1 ORDER BY paid_on DESC, created_at DESC`,
    [assignmentId],
  );
  return rows;
}

async function findPayment(paymentId, client = pool, { lock = false } = {}) {
  const { rows } = await client.query(
    `SELECT ${PAYMENT_COLUMNS} FROM manager_payments WHERE id = $1 ${lock ? 'FOR UPDATE' : ''}`,
    [paymentId],
  );
  return rows[0] || null;
}

async function voidPayment(client, paymentId, { voidedBy, reason }) {
  const { rows } = await client.query(
    `UPDATE manager_payments SET voided_at = NOW(), voided_by = $2, void_reason = $3
     WHERE id = $1 AND voided_at IS NULL
     RETURNING ${PAYMENT_COLUMNS}`,
    [paymentId, voidedBy, reason],
  );
  return rows[0] || null;
}

async function revoke(client, assignmentId) {
  const { rows } = await client.query(
    `UPDATE parcel_managers SET is_active = FALSE, revoked_at = NOW()
     WHERE id = $1 AND is_active
     RETURNING id, parcel_id, manager_id, is_active, revoked_at`,
    [assignmentId],
  );
  return rows[0] || null;
}

/** May the manager see this receipt? Only when it is on one of their payments. */
async function receiptBelongsToManager(attachmentId, managerId) {
  const { rows } = await query(
    `SELECT 1 FROM manager_payments WHERE receipt_attachment_id = $1 AND manager_id = $2 LIMIT 1`,
    [attachmentId, managerId],
  );
  return rows.length > 0;
}

module.exports = {
  currentScale, listScales, insertScale, scaleFollowingAssignments,
  insertRate, listRates,
  pendingProposal, lastClosedProposal, insertProposal, closeProposal,
  assignmentForPay, assignmentsOfManager,
  earnedByMonth, paidTotal, balance,
  insertPayment, listPayments, findPayment, voidPayment, revoke,
  receiptBelongsToManager,
};
