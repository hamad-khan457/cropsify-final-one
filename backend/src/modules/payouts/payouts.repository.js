/**
 * SQL for paying managers through Cropsify: payout accounts, transfers, their
 * event timeline, and the reimbursement columns this module owns on expenses.
 *
 * Every function that takes `client` runs inside the caller's transaction; the
 * default is the pool, for plain reads.
 */
const { query } = require('../../config/database');

const pool = { query };

const ACCOUNT_COLUMNS = `id, user_id, method, account_title, account_number, account_last4, bank_name,
       usable_from, is_current, created_at, replaced_at, fingerprint, verified_via`;

const TRANSFER_COLUMNS = `id, ref, assignment_id, parcel_id, owner_id, manager_id, kind,
       salary_pkr, reimbursement_pkr, amount_pkr,
       collect_status, collect_ref, collect_code, collect_message, collected_at,
       payout_status, payout_account_id, payout_provider, payout_ref, payout_code, payout_message,
       payout_attempts, next_attempt_at, sent_at,
       received_at, disputed_at, dispute_note,
       issue, issue_opened_at, issue_resolved_at, resolved_by, resolution, resolution_note,
       manual_reference, manual_slip_id, created_at, updated_at`;

const prefixed = (cols, alias) => cols
  .split(/,\s*/).map((c) => c.trim()).filter(Boolean).map((c) => `${alias}.${c}`).join(', ');

// ---------------------------------------------------------------------------
// Payout accounts
// ---------------------------------------------------------------------------

async function currentAccount(userId, client = pool) {
  const { rows } = await client.query(
    `SELECT ${ACCOUNT_COLUMNS} FROM payout_accounts WHERE user_id = $1 AND is_current`,
    [userId],
  );
  return rows[0] || null;
}

async function findAccount(id, client = pool) {
  const { rows } = await client.query(`SELECT ${ACCOUNT_COLUMNS} FROM payout_accounts WHERE id = $1`, [id]);
  return rows[0] || null;
}

/** The new account becomes current; the old one is kept as history. */
async function replaceAccount(client, userId, { method, accountTitle, accountNumber, accountLast4, bankName,
                                                holdHours, fingerprint = null, verifiedVia = null }) {
  await client.query(
    `UPDATE payout_accounts SET is_current = FALSE, replaced_at = NOW()
      WHERE user_id = $1 AND is_current`,
    [userId],
  );
  const { rows } = await client.query(
    `INSERT INTO payout_accounts
       (user_id, method, account_title, account_number, account_last4, bank_name, usable_from,
        fingerprint, verified_via)
     VALUES ($1,$2,$3,$4,$5,$6, NOW() + make_interval(hours => $7), $8, $9)
     RETURNING ${ACCOUNT_COLUMNS}`,
    [userId, method, accountTitle, accountNumber, accountLast4, bankName ?? null, holdHours,
     fingerprint, verifiedVia],
  );
  return rows[0];
}

/** Whether the user has ever had an account (a first one needs no safety hold). */
async function hasAnyAccount(userId, client = pool) {
  const { rows } = await client.query('SELECT 1 FROM payout_accounts WHERE user_id = $1 LIMIT 1', [userId]);
  return rows.length > 0;
}

/** Current accounts saved before fingerprints existed (062), to fill in. */
async function accountsWithoutFingerprint(limit = 200) {
  const { rows } = await query(
    `SELECT id, account_number FROM payout_accounts WHERE is_current AND fingerprint IS NULL LIMIT $1`, [limit],
  );
  return rows;
}

async function setFingerprint(id, fingerprint) {
  await query('UPDATE payout_accounts SET fingerprint = $2 WHERE id = $1 AND fingerprint IS NULL', [id, fingerprint]);
}

/** Other users whose current account has this fingerprint. */
async function usersSharingAccount(fingerprint, userId, client = pool) {
  const { rows } = await client.query(
    `SELECT a.user_id, u.full_name, u.role FROM payout_accounts a JOIN users u ON u.id = a.user_id
      WHERE a.is_current AND a.fingerprint = $1 AND a.user_id <> $2`,
    [fingerprint, userId],
  );
  return rows;
}

/** Other users whose registered phone is this mobile number (last 10 digits compared). */
async function usersWithPhone(mobile, userId, client = pool) {
  const { rows } = await client.query(
    `SELECT id, full_name, role FROM users
      WHERE id <> $2 AND phone IS NOT NULL
        AND right(regexp_replace(phone, '[^0-9]', '', 'g'), 10) = right($1, 10)`,
    [mobile, userId],
  );
  return rows;
}

async function phoneOf(userId, client = pool) {
  const { rows } = await client.query('SELECT phone, full_name, role FROM users WHERE id = $1', [userId]);
  return rows[0] || null;
}

/** The managers and landowners of the parcels a worker is on — told when their account changes. */
async function peopleAroundWorker(userId) {
  const { rows } = await query(
    `SELECT DISTINCT x.user_id FROM (
       SELECT pm.manager_id AS user_id FROM workers w
         JOIN parcel_managers pm ON pm.parcel_id = w.parcel_id AND pm.is_active
        WHERE w.user_id = $1 AND w.is_active
       UNION
       SELECT p.owner_id FROM workers w JOIN parcels p ON p.id = w.parcel_id
        WHERE w.user_id = $1 AND w.is_active) x`,
    [userId],
  );
  return rows.map((r) => r.user_id);
}

// ---------------------------------------------------------------------------
// Account requests — a worker's account waiting for the code texted to them
// ---------------------------------------------------------------------------

const REQUEST_COLUMNS = `id, user_id, method, account_title, account_number, account_last4, bank_name,
       fingerprint, code_hash, sent_to_last4, attempts, expires_at, used_at, created_at`;

async function insertAccountRequest(client, { id, userId, method, accountTitle, accountNumber, accountLast4,
                                              bankName, fingerprint, codeHash, sentToLast4, minutes }) {
  // An older request still open is closed: only the latest code works.
  await client.query(
    'UPDATE payout_account_requests SET used_at = NOW() WHERE user_id = $1 AND used_at IS NULL', [userId],
  );
  const { rows } = await client.query(
    `INSERT INTO payout_account_requests
       (id, user_id, method, account_title, account_number, account_last4, bank_name, fingerprint,
        code_hash, sent_to_last4, expires_at)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10, NOW() + make_interval(mins => $11))
     RETURNING ${REQUEST_COLUMNS}`,
    [id, userId, method, accountTitle, accountNumber, accountLast4, bankName ?? null, fingerprint,
     codeHash, sentToLast4 ?? null, minutes],
  );
  return rows[0];
}

async function findAccountRequest(id, client = pool, { lock = false } = {}) {
  const { rows } = await client.query(
    `SELECT ${REQUEST_COLUMNS} FROM payout_account_requests WHERE id = $1 ${lock ? 'FOR UPDATE' : ''}`, [id],
  );
  return rows[0] || null;
}

async function openAccountRequest(userId) {
  const { rows } = await query(
    `SELECT ${REQUEST_COLUMNS} FROM payout_account_requests
      WHERE user_id = $1 AND used_at IS NULL AND expires_at > NOW()
      ORDER BY created_at DESC LIMIT 1`,
    [userId],
  );
  return rows[0] || null;
}

async function countRecentAccountRequests(userId, minutes = 60) {
  const { rows } = await query(
    `SELECT COUNT(*)::int AS n FROM payout_account_requests
      WHERE user_id = $1 AND created_at > NOW() - make_interval(mins => $2)`,
    [userId, minutes],
  );
  return rows[0].n;
}

async function noteAccountRequestAttempt(client, id) {
  await client.query('UPDATE payout_account_requests SET attempts = attempts + 1 WHERE id = $1', [id]);
}

async function useAccountRequest(client, id) {
  await client.query('UPDATE payout_account_requests SET used_at = NOW() WHERE id = $1', [id]);
}

// ---------------------------------------------------------------------------
// Reimbursements — approved expenses the manager paid from their own pocket
// ---------------------------------------------------------------------------

const REIMBURSE_COLUMNS = `e.id, e.parcel_id, e.category, e.amount_pkr, e.description, e.submitted_at,
       e.reviewed_at, e.reimbursement_transfer_id, e.reimbursed_at, e.reimbursed_method`;

/** Approved own-pocket expenses on this parcel by this manager, not yet repaid or reserved. */
async function outstandingReimbursements(parcelId, managerId, client = pool, { lock = false } = {}) {
  const { rows } = await client.query(
    `SELECT ${REIMBURSE_COLUMNS} FROM expenses e
      WHERE e.parcel_id = $1 AND e.submitted_by = $2
        AND e.paid_by_submitter AND e.status = 'approved'
        AND e.reimbursed_at IS NULL AND e.reimbursement_transfer_id IS NULL
      ORDER BY e.reviewed_at NULLS LAST, e.submitted_at
      ${lock ? 'FOR UPDATE OF e' : ''}`,
    [parcelId, managerId],
  );
  return rows;
}

/** Every own-pocket expense of this manager on this parcel, approved, with its repayment state. */
async function reimbursementHistory(parcelId, managerId, client = pool) {
  const { rows } = await client.query(
    `SELECT ${REIMBURSE_COLUMNS} FROM expenses e
      WHERE e.parcel_id = $1 AND e.submitted_by = $2
        AND e.paid_by_submitter AND e.status = 'approved'
      ORDER BY e.reviewed_at DESC NULLS LAST, e.submitted_at DESC
      LIMIT 50`,
    [parcelId, managerId],
  );
  return rows;
}

async function reserveReimbursements(client, expenseIds, transferId) {
  if (!expenseIds.length) return;
  await client.query(
    `UPDATE expenses SET reimbursement_transfer_id = $2
      WHERE id = ANY($1::uuid[]) AND reimbursed_at IS NULL`,
    [expenseIds, transferId],
  );
}

/** A checkout that failed gives its expenses back to "owed". */
async function releaseReimbursements(client, transferId) {
  await client.query(
    `UPDATE expenses SET reimbursement_transfer_id = NULL
      WHERE reimbursement_transfer_id = $1 AND reimbursed_at IS NULL`,
    [transferId],
  );
}

async function markReimbursedByTransfer(client, transferId) {
  await client.query(
    `UPDATE expenses SET reimbursed_at = NOW(), reimbursed_method = 'cropsify'
      WHERE reimbursement_transfer_id = $1 AND reimbursed_at IS NULL`,
    [transferId],
  );
}

/** Repaid outside the app (cash, the landowner's own transfer) as part of a settlement. */
async function markReimbursedOffline(client, parcelId, managerId, method) {
  const { rows } = await client.query(
    `UPDATE expenses SET reimbursed_at = NOW(), reimbursed_method = $3
      WHERE parcel_id = $1 AND submitted_by = $2
        AND paid_by_submitter AND status = 'approved'
        AND reimbursed_at IS NULL AND reimbursement_transfer_id IS NULL
      RETURNING id, amount_pkr`,
    [parcelId, managerId, method],
  );
  return rows;
}

// ---------------------------------------------------------------------------
// Transfers
// ---------------------------------------------------------------------------

async function insertTransfer(client, { ref, assignmentId, parcelId, ownerId, managerId, kind,
                                        salaryPkr, reimbursementPkr }) {
  const { rows } = await client.query(
    `INSERT INTO manager_transfers
       (ref, assignment_id, parcel_id, owner_id, manager_id, kind, salary_pkr, reimbursement_pkr, amount_pkr)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8, $7::numeric + $8::numeric)
     RETURNING ${TRANSFER_COLUMNS}`,
    [ref, assignmentId, parcelId, ownerId, managerId, kind, salaryPkr, reimbursementPkr],
  );
  return rows[0];
}

async function findTransfer(id, client = pool, { lock = false } = {}) {
  const { rows } = await client.query(
    `SELECT ${TRANSFER_COLUMNS} FROM manager_transfers WHERE id = $1 ${lock ? 'FOR UPDATE' : ''}`,
    [id],
  );
  return rows[0] || null;
}

async function findByRef(ref, client = pool) {
  const { rows } = await client.query(`SELECT ${TRANSFER_COLUMNS} FROM manager_transfers WHERE ref = $1`, [ref]);
  return rows[0] || null;
}

async function findByCollectRef(collectRef) {
  const { rows } = await query(
    `SELECT ${TRANSFER_COLUMNS} FROM manager_transfers WHERE collect_ref = $1`, [collectRef],
  );
  return rows[0] || null;
}

/** Checkouts still waiting for Safepay on this assignment. */
async function openCheckouts(assignmentId, client = pool) {
  const { rows } = await client.query(
    `SELECT ${TRANSFER_COLUMNS} FROM manager_transfers
      WHERE assignment_id = $1 AND collect_status = 'pending'
      ORDER BY created_at`,
    [assignmentId],
  );
  return rows;
}

/**
 * The column each patch key writes. Only these can change through update();
 * the keys are never taken from a request.
 */
const PATCHABLE = {
  collectRef: 'collect_ref',
  collectCode: 'collect_code',
  collectMessage: 'collect_message',
  payoutStatus: 'payout_status',
  payoutAccountId: 'payout_account_id',
  payoutProvider: 'payout_provider',
  payoutRef: 'payout_ref',
  payoutCode: 'payout_code',
  payoutMessage: 'payout_message',
  payoutAttempts: 'payout_attempts',
  nextAttemptAt: 'next_attempt_at',
  sentAt: 'sent_at',
  receivedAt: 'received_at',
  disputedAt: 'disputed_at',
  disputeNote: 'dispute_note',
  issue: 'issue',
  issueOpenedAt: 'issue_opened_at',
  issueResolvedAt: 'issue_resolved_at',
  resolvedBy: 'resolved_by',
  resolution: 'resolution',
  resolutionNote: 'resolution_note',
  manualReference: 'manual_reference',
  manualSlipId: 'manual_slip_id',
};

/** `{ now: true }` as a value writes NOW(). */
async function update(client, id, patch) {
  const sets = [];
  const params = [id];
  for (const [key, value] of Object.entries(patch)) {
    const col = PATCHABLE[key];
    if (!col) throw new Error(`manager_transfers: "${key}" cannot be updated`);
    if (value && value.now === true) {
      sets.push(`${col} = NOW()`);
    } else {
      params.push(value);
      sets.push(`${col} = $${params.length}`);
    }
  }
  if (!sets.length) return findTransfer(id, client);
  const { rows } = await client.query(
    `UPDATE manager_transfers SET ${sets.join(', ')}, updated_at = NOW()
      WHERE id = $1 RETURNING ${TRANSFER_COLUMNS}`,
    params,
  );
  return rows[0] || null;
}

/**
 * Settle leg 1. Changes the row only while it is pending, so a payment settled
 * twice (return page racing the job or a webhook) counts once. Returns the row
 * when this call made the change, else null.
 */
async function settleCollection(client, id, { status, code, message }) {
  const paid = status === 'paid';
  const { rows } = await client.query(
    `UPDATE manager_transfers
        SET collect_status = $2::varchar, collect_code = $3, collect_message = $4,
            collected_at = CASE WHEN $2::varchar = 'paid' THEN NOW() ELSE collected_at END,
            payout_status = CASE WHEN $2::varchar = 'paid' THEN 'queued' ELSE 'cancelled' END,
            next_attempt_at = CASE WHEN $2::varchar = 'paid' THEN NOW() ELSE NULL END,
            updated_at = NOW()
      WHERE id = $1 AND collect_status = 'pending'
      RETURNING ${TRANSFER_COLUMNS}`,
    [id, paid ? 'paid' : 'failed', code ?? null, message ?? null],
  );
  return rows[0] || null;
}

/** Keep Safepay's latest word on a checkout that is still open. */
async function noteCollection(id, { code, message }) {
  await query(
    `UPDATE manager_transfers
        SET collect_code = COALESCE($2, collect_code), collect_message = COALESCE($3, collect_message),
            updated_at = NOW()
      WHERE id = $1 AND collect_status = 'pending'`,
    [id, code ?? null, message ?? null],
  );
}

/** Pending checkouts at least `seconds` old, for the job to ask Safepay about. */
async function stalePendingCollections(seconds, ownerIds = null) {
  const { rows } = await query(
    `SELECT ${TRANSFER_COLUMNS} FROM manager_transfers
      WHERE collect_status = 'pending' AND created_at <= NOW() - make_interval(secs => $1)
        AND ($2::uuid[] IS NULL OR owner_id = ANY($2))
      ORDER BY created_at LIMIT 100`,
    [seconds, ownerIds],
  );
  return rows;
}

/** Payouts the engine should move on now. */
async function duePayouts(ownerIds = null, limit = 50) {
  const { rows } = await query(
    `SELECT id FROM manager_transfers
      WHERE ((payout_status IN ('queued','on_hold') AND next_attempt_at <= NOW())
             OR payout_status = 'processing')
        AND ($1::uuid[] IS NULL OR owner_id = ANY($1))
      ORDER BY next_attempt_at NULLS FIRST, created_at
      LIMIT $2`,
    [ownerIds, limit],
  );
  return rows.map((r) => r.id);
}

/** A manager's transfers waiting for an account (none yet, or failed on a bad one). */
async function waitingForAccount(managerId, client = pool) {
  const { rows } = await client.query(
    `SELECT ${TRANSFER_COLUMNS} FROM manager_transfers
      WHERE manager_id = $1
        AND (payout_status = 'on_hold'
             OR (payout_status = 'failed' AND issue IN ('payout_failed','no_account')
                 AND issue_resolved_at IS NULL))
      FOR UPDATE`,
    [managerId],
  );
  return rows;
}

const VIEW_JOINS = `
     JOIN parcels p ON p.id = t.parcel_id
     JOIN users o   ON o.id = t.owner_id
     JOIN users m   ON m.id = t.manager_id
     LEFT JOIN payout_accounts a ON a.id = t.payout_account_id`;

const VIEW_COLUMNS = `${prefixed(TRANSFER_COLUMNS, 't')},
       p.name AS parcel_name, o.full_name AS owner_name, m.full_name AS manager_name,
       m.phone AS manager_phone, a.method AS account_method, a.account_title,
       a.account_last4, a.bank_name`;

async function listForAssignment(assignmentId, client = pool) {
  const { rows } = await client.query(
    `SELECT ${VIEW_COLUMNS} FROM manager_transfers t ${VIEW_JOINS}
      WHERE t.assignment_id = $1
      ORDER BY t.created_at DESC LIMIT 50`,
    [assignmentId],
  );
  return rows;
}

async function findView(id, client = pool) {
  const { rows } = await client.query(
    `SELECT ${VIEW_COLUMNS} FROM manager_transfers t ${VIEW_JOINS} WHERE t.id = $1`,
    [id],
  );
  return rows[0] || null;
}

/**
 * The admin's queue.
 *   attention    an open issue
 *   in_progress  paid by the landowner, not yet with the manager
 *   completed    sent or paid by hand
 *   awaiting     the landowner has not finished paying
 *   failed       the landowner's payment did not go through
 */
const VIEW_FILTERS = {
  attention: "t.issue IS NOT NULL AND t.issue_resolved_at IS NULL",
  in_progress: "t.payout_status IN ('queued','on_hold','processing') AND (t.issue IS NULL OR t.issue_resolved_at IS NOT NULL)",
  completed: "t.payout_status IN ('sent','manual')",
  awaiting: "t.collect_status = 'pending'",
  failed: "t.collect_status = 'failed'",
  all: 'TRUE',
};

async function adminList({ view = 'all', search = '', limit = 50, offset = 0 }) {
  const where = [VIEW_FILTERS[view] || 'TRUE'];
  const params = [];
  if (search) {
    params.push(`%${search}%`);
    where.push(`(t.ref ILIKE $${params.length} OR m.full_name ILIKE $${params.length}
                 OR o.full_name ILIKE $${params.length} OR p.name ILIKE $${params.length}
                 OR t.payout_ref ILIKE $${params.length})`);
  }
  params.push(limit, offset);
  const { rows } = await query(
    `SELECT ${VIEW_COLUMNS}, COUNT(*) OVER() AS total_count
       FROM manager_transfers t ${VIEW_JOINS}
      WHERE ${where.join(' AND ')}
      ORDER BY (t.issue IS NOT NULL AND t.issue_resolved_at IS NULL) DESC, t.created_at DESC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  return { rows, total: rows[0] ? Number(rows[0].total_count) : 0 };
}

async function adminCounts() {
  const { rows } = await query(
    `SELECT ${Object.entries(VIEW_FILTERS).map(([k, f]) => `COUNT(*) FILTER (WHERE ${f})::int AS ${k}`).join(', ')},
            COALESCE(SUM(t.amount_pkr) FILTER (WHERE t.collect_status = 'paid'), 0)::numeric AS collected_pkr,
            COALESCE(SUM(t.amount_pkr) FILTER (WHERE t.payout_status IN ('sent','manual')), 0)::numeric AS paid_out_pkr,
            COALESCE(SUM(t.amount_pkr) FILTER (
              WHERE t.collect_status = 'paid' AND t.payout_status NOT IN ('sent','manual')), 0)::numeric AS held_pkr
       FROM manager_transfers t`,
  );
  return rows[0];
}

// ---------------------------------------------------------------------------
// Events
// ---------------------------------------------------------------------------

async function addEvent(client, transferId, { actor, actorId = null, event, message = null, detail = null }) {
  await client.query(
    `INSERT INTO manager_transfer_events (transfer_id, actor, actor_id, event, message, detail)
     VALUES ($1,$2,$3,$4,$5,$6)`,
    [transferId, actor, actorId, event, message, detail ? JSON.stringify(detail) : null],
  );
}

async function listEvents(transferId, client = pool) {
  const { rows } = await client.query(
    `SELECT ev.id, ev.actor, ev.actor_id, u.full_name AS actor_name, ev.event, ev.message, ev.detail, ev.created_at
       FROM manager_transfer_events ev
       LEFT JOIN users u ON u.id = ev.actor_id
      WHERE ev.transfer_id = $1
      ORDER BY ev.id`,
    [transferId],
  );
  return rows;
}

// ---------------------------------------------------------------------------
// Visibility
// ---------------------------------------------------------------------------

/**
 * May this user see this payout slip? The transfer's landowner and manager
 * may; for a worker's wage payout, its landowner, manager and worker.
 */
async function slipVisibleTo(attachmentId, userId) {
  const { rows } = await query(
    `SELECT 1 FROM manager_transfers
      WHERE manual_slip_id = $1 AND (owner_id = $2 OR manager_id = $2)
     UNION ALL
     SELECT 1 FROM wage_request_lines l JOIN wage_requests r ON r.id = l.wage_request_id
      WHERE l.manual_slip_id = $1 AND (r.owner_id = $2 OR r.manager_id = $2 OR l.worker_user_id = $2)
     LIMIT 1`,
    [attachmentId, userId],
  );
  return rows.length > 0;
}

module.exports = {
  currentAccount, findAccount, replaceAccount, hasAnyAccount,
  accountsWithoutFingerprint, setFingerprint, usersSharingAccount, usersWithPhone, phoneOf, peopleAroundWorker,
  insertAccountRequest, findAccountRequest, openAccountRequest, countRecentAccountRequests,
  noteAccountRequestAttempt, useAccountRequest,
  outstandingReimbursements, reimbursementHistory, reserveReimbursements, releaseReimbursements,
  markReimbursedByTransfer, markReimbursedOffline,
  insertTransfer, findTransfer, findByRef, findByCollectRef, openCheckouts, update,
  settleCollection, noteCollection, stalePendingCollections, duePayouts, waitingForAccount,
  listForAssignment, findView, adminList, adminCounts,
  addEvent, listEvents, slipVisibleTo,
};
