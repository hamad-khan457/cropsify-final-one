/**
 * SQL for workers' wage requests and their payouts: the request (one period,
 * one parcel, approved and paid once by the landowner), its lines (one per
 * worker — the breakdown and that worker's payout leg) and the timeline.
 *
 * Functions taking `client` run inside the caller's transaction; the default
 * is the pool, for plain reads.
 */
const { query } = require('../../config/database');

const pool = { query };

const REQUEST_COLUMNS = `id, ref, parcel_id, owner_id, manager_id, period_start, period_end, note,
       cropsify_pkr, cash_pkr, total_pkr, status, decided_at, reject_reason,
       checkout_ref, collect_status, collect_ref, collect_code, collect_message,
       checkout_opened_at, collected_at, old_trackers,
       issue, issue_opened_at, issue_resolved_at, resolved_by, resolution_note,
       paid_by, settles_worker, created_at, updated_at`;

const LINE_COLUMNS = `id, wage_request_id, seq, worker_id, worker_user_id, worker_name,
       days_present, days_late, days_absent, days_leave, daily_wage_pkr, late_deduction_pct,
       earned_pkr, adjustment_pkr, adjustment_reason, amount_pkr, pay_method,
       account_flags, flag_released_at,
       payout_status, payout_account_id, payout_provider, payout_ref, payout_code, payout_message,
       payout_attempts, next_attempt_at, sent_at, cash_paid_at,
       received_at, disputed_at, dispute_note,
       issue, issue_opened_at, issue_resolved_at, resolved_by, resolution, resolution_note,
       manual_reference, manual_slip_id, created_at, updated_at`;

const prefixed = (cols, alias) => cols
  .split(/,\s*/).map((c) => c.trim()).filter(Boolean).map((c) => `${alias}.${c}`).join(', ');

// ---------------------------------------------------------------------------
// Parcels and people
// ---------------------------------------------------------------------------

async function parcelInfo(parcelId, client = pool) {
  const { rows } = await client.query(
    'SELECT id, name, owner_id FROM parcels WHERE id = $1 AND is_active', [parcelId],
  );
  return rows[0] || null;
}

/** Serialises wage requests on one parcel, so two cannot claim the same days. */
async function lockParcel(client, parcelId) {
  await client.query('SELECT id FROM parcels WHERE id = $1 FOR UPDATE', [parcelId]);
}

async function personOf(userId, client = pool) {
  const { rows } = await client.query('SELECT id, full_name, role, lang FROM users WHERE id = $1', [userId]);
  return rows[0] || null;
}

/**
 * Lines of live requests (submitted or approved) that already cover any of
 * these workers' days in the period.
 */
async function overlappingLines(workerIds, from, to, client = pool) {
  if (!workerIds.length) return [];
  const { rows } = await client.query(
    `SELECT l.worker_id, r.ref, r.period_start, r.period_end, r.status
       FROM wage_request_lines l JOIN wage_requests r ON r.id = l.wage_request_id
      WHERE l.worker_id = ANY($1::uuid[]) AND r.status IN ('submitted','approved')
        AND daterange(r.period_start, r.period_end, '[]') && daterange($2::date, $3::date, '[]')`,
    [workerIds, from, to],
  );
  return rows;
}

/**
 * A worker's worked days (present or late) not yet paid: since [since], and
 * after the last day a live request of theirs covers — one approved, or one sent
 * to the landowner to pay. A manager's own payment counts only once it is paid:
 * an unfinished checkout must not let them remove the worker unpaid.
 * Pay runs forward from the last payment, as a manager's salary does, so this
 * is one unbroken span a single request can pay.
 */
async function unpaidDays(workerId, since, client = pool) {
  const { rows } = await client.query(
    `WITH covered AS (
       SELECT MAX(r.period_end) AS last_paid
         FROM wage_request_lines l JOIN wage_requests r ON r.id = l.wage_request_id
        WHERE l.worker_id = $1
          AND (r.status = 'approved' OR (r.status = 'submitted' AND r.paid_by = 'landowner')))
     SELECT COUNT(a.*)::int AS days, MIN(a.work_date)::text AS first_day, MAX(a.work_date)::text AS last_day,
            (SELECT last_paid::text FROM covered) AS last_paid
       FROM attendance a
      WHERE a.worker_id = $1 AND a.status IN ('present','late') AND a.work_date >= $2::date
        AND a.work_date > COALESCE((SELECT last_paid FROM covered), '-infinity'::date)`,
    [workerId, since],
  );
  return rows[0];
}

/** The still-open (submitted) request that has this worker in it, newest first. */
async function openRequestFor(workerId, client = pool) {
  const { rows } = await client.query(
    `SELECT ${prefixed(REQUEST_COLUMNS, 'r')}
       FROM wage_requests r JOIN wage_request_lines l ON l.wage_request_id = r.id
      WHERE l.worker_id = $1 AND r.status = 'submitted'
      ORDER BY r.created_at DESC LIMIT 1`,
    [workerId],
  );
  return rows[0] || null;
}

// ---------------------------------------------------------------------------
// Requests
// ---------------------------------------------------------------------------

async function insertRequest(client, { ref, parcelId, ownerId, managerId, from, to, note, cropsifyPkr, cashPkr,
                                        paidBy = 'landowner', settlesWorker = false }) {
  const { rows } = await client.query(
    `INSERT INTO wage_requests
       (ref, parcel_id, owner_id, manager_id, period_start, period_end, note, cropsify_pkr, cash_pkr, total_pkr,
        paid_by, settles_worker)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9, $8::numeric + $9::numeric, $10, $11)
     RETURNING ${REQUEST_COLUMNS}`,
    [ref, parcelId, ownerId, managerId, from, to, note ?? null, cropsifyPkr, cashPkr, paidBy, settlesWorker],
  );
  return rows[0];
}

async function insertLine(client, l) {
  const { rows } = await client.query(
    `INSERT INTO wage_request_lines
       (wage_request_id, seq, worker_id, worker_user_id, worker_name,
        days_present, days_late, days_absent, days_leave, daily_wage_pkr, late_deduction_pct,
        earned_pkr, adjustment_pkr, adjustment_reason, amount_pkr, pay_method, account_flags)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14, $12::numeric + $13::numeric, $15, $16)
     RETURNING ${LINE_COLUMNS}`,
    [l.requestId, l.seq, l.workerId, l.workerUserId ?? null, l.workerName,
     l.present, l.late, l.absent, l.leave, l.dailyWagePkr, l.lateDeductionPct,
     l.earnedPkr, l.adjustmentPkr, l.adjustmentReason ?? null, l.payMethod, l.flags || []],
  );
  return rows[0];
}

async function findRequest(id, client = pool, { lock = false } = {}) {
  const { rows } = await client.query(
    `SELECT ${REQUEST_COLUMNS} FROM wage_requests WHERE id = $1 ${lock ? 'FOR UPDATE' : ''}`, [id],
  );
  return rows[0] || null;
}

async function findRequestByCheckoutRef(ref) {
  const { rows } = await query(`SELECT ${REQUEST_COLUMNS} FROM wage_requests WHERE checkout_ref = $1`, [ref]);
  return rows[0] || null;
}

/** By a Safepay tracker: the current checkout's, or one it replaced. */
async function findRequestByTracker(tracker) {
  const { rows } = await query(
    `SELECT ${REQUEST_COLUMNS} FROM wage_requests WHERE collect_ref = $1 OR $1 = ANY(old_trackers) LIMIT 1`,
    [tracker],
  );
  return rows[0] || null;
}

const REQUEST_PATCHABLE = {
  status: 'status',
  decidedAt: 'decided_at',
  rejectReason: 'reject_reason',
  checkoutRef: 'checkout_ref',
  collectStatus: 'collect_status',
  collectRef: 'collect_ref',
  collectCode: 'collect_code',
  collectMessage: 'collect_message',
  checkoutOpenedAt: 'checkout_opened_at',
  collectedAt: 'collected_at',
  issue: 'issue',
  issueOpenedAt: 'issue_opened_at',
  issueResolvedAt: 'issue_resolved_at',
  resolvedBy: 'resolved_by',
  resolutionNote: 'resolution_note',
};

const LINE_PATCHABLE = {
  payoutStatus: 'payout_status',
  payoutAccountId: 'payout_account_id',
  payoutProvider: 'payout_provider',
  payoutRef: 'payout_ref',
  payoutCode: 'payout_code',
  payoutMessage: 'payout_message',
  payoutAttempts: 'payout_attempts',
  nextAttemptAt: 'next_attempt_at',
  sentAt: 'sent_at',
  cashPaidAt: 'cash_paid_at',
  receivedAt: 'received_at',
  disputedAt: 'disputed_at',
  disputeNote: 'dispute_note',
  flagReleasedAt: 'flag_released_at',
  issue: 'issue',
  issueOpenedAt: 'issue_opened_at',
  issueResolvedAt: 'issue_resolved_at',
  resolvedBy: 'resolved_by',
  resolution: 'resolution',
  resolutionNote: 'resolution_note',
  manualReference: 'manual_reference',
  manualSlipId: 'manual_slip_id',
};

/** `{ now: true }` writes NOW(). Keys come from the allow-lists above, never a request. */
function buildSets(table, allow, patch, params) {
  const sets = [];
  for (const [key, value] of Object.entries(patch)) {
    const col = allow[key];
    if (!col) throw new Error(`${table}: "${key}" cannot be updated`);
    if (value && value.now === true) {
      sets.push(`${col} = NOW()`);
    } else {
      params.push(value);
      sets.push(`${col} = $${params.length}`);
    }
  }
  return sets;
}

async function updateRequest(client, id, patch, { pushTracker = null } = {}) {
  const params = [id];
  const sets = buildSets('wage_requests', REQUEST_PATCHABLE, patch, params);
  if (pushTracker) {
    params.push(pushTracker);
    sets.push(`old_trackers = array_append(old_trackers, $${params.length})`);
  }
  if (!sets.length) return findRequest(id, client);
  const { rows } = await client.query(
    `UPDATE wage_requests SET ${sets.join(', ')}, updated_at = NOW() WHERE id = $1 RETURNING ${REQUEST_COLUMNS}`,
    params,
  );
  return rows[0] || null;
}

/**
 * Settle the open checkout. Changes the row only while that checkout is still
 * pending, so a payment settled twice (return page, job, webhook) counts once.
 */
async function settleCollection(client, id, checkoutRef, { status, code, message }) {
  const paid = status === 'paid';
  const { rows } = await client.query(
    `UPDATE wage_requests
        SET collect_status = $3::varchar, collect_code = $4, collect_message = $5,
            collected_at = CASE WHEN $3::varchar = 'paid' THEN NOW() ELSE collected_at END,
            status = CASE WHEN $3::varchar = 'paid' THEN 'approved' ELSE status END,
            decided_at = CASE WHEN $3::varchar = 'paid' THEN NOW() ELSE decided_at END,
            updated_at = NOW()
      WHERE id = $1 AND checkout_ref = $2 AND collect_status = 'pending'
      RETURNING ${REQUEST_COLUMNS}`,
    [id, checkoutRef, paid ? 'paid' : 'failed', code ?? null, message ?? null],
  );
  return rows[0] || null;
}

async function noteCollection(id, { code, message }) {
  await query(
    `UPDATE wage_requests
        SET collect_code = COALESCE($2, collect_code), collect_message = COALESCE($3, collect_message),
            updated_at = NOW()
      WHERE id = $1 AND collect_status = 'pending'`,
    [id, code ?? null, message ?? null],
  );
}

async function stalePendingCollections(seconds, ownerIds = null) {
  const { rows } = await query(
    `SELECT ${REQUEST_COLUMNS} FROM wage_requests
      WHERE collect_status = 'pending' AND checkout_opened_at <= NOW() - make_interval(secs => $1)
        AND ($2::uuid[] IS NULL OR owner_id = ANY($2))
      ORDER BY checkout_opened_at LIMIT 100`,
    [seconds, ownerIds],
  );
  return rows;
}

const REQUEST_VIEW = `${prefixed(REQUEST_COLUMNS, 'r')},
       p.name AS parcel_name, o.full_name AS owner_name, m.full_name AS manager_name,
       (SELECT COUNT(*)::int FROM wage_request_lines x WHERE x.wage_request_id = r.id) AS line_count,
       (SELECT COUNT(*)::int FROM wage_request_lines x
         WHERE x.wage_request_id = r.id AND (x.received_at IS NOT NULL)) AS received_count,
       (SELECT COUNT(*)::int FROM wage_request_lines x
         WHERE x.wage_request_id = r.id AND x.issue IS NOT NULL AND x.issue_resolved_at IS NULL) AS open_issues`;

const REQUEST_JOINS = `
     JOIN parcels p ON p.id = r.parcel_id
     JOIN users o ON o.id = r.owner_id
     JOIN users m ON m.id = r.manager_id`;

async function findRequestView(id, client = pool) {
  const { rows } = await client.query(`SELECT ${REQUEST_VIEW} FROM wage_requests r ${REQUEST_JOINS} WHERE r.id = $1`, [id]);
  return rows[0] || null;
}

/** Requests the caller is a party to: as landowner, or as the manager who asked. */
async function listRequests({ ownerId = null, managerId = null, parcelId = null, status = null, limit = 50 }) {
  const { rows } = await query(
    `SELECT ${REQUEST_VIEW} FROM wage_requests r ${REQUEST_JOINS}
      WHERE ($1::uuid IS NULL OR r.owner_id = $1)
        AND ($2::uuid IS NULL OR r.manager_id = $2)
        AND ($3::uuid IS NULL OR r.parcel_id = $3)
        AND ($4::varchar IS NULL OR r.status = $4)
      ORDER BY (r.status = 'submitted') DESC, r.created_at DESC
      LIMIT $5`,
    [ownerId, managerId, parcelId, status, limit],
  );
  return rows;
}

// ---------------------------------------------------------------------------
// Lines
// ---------------------------------------------------------------------------

const LINE_VIEW = `${prefixed(LINE_COLUMNS, 'l')},
       r.ref, r.parcel_id, r.owner_id, r.manager_id, r.period_start, r.period_end,
       r.status AS request_status, r.collect_status, r.paid_by,
       p.name AS parcel_name, o.full_name AS owner_name, m.full_name AS manager_name,
       a.method AS account_method, a.account_title, a.account_last4, a.bank_name`;

const LINE_JOINS = `
     JOIN wage_requests r ON r.id = l.wage_request_id
     JOIN parcels p ON p.id = r.parcel_id
     JOIN users o ON o.id = r.owner_id
     JOIN users m ON m.id = r.manager_id
     LEFT JOIN payout_accounts a ON a.id = l.payout_account_id`;

async function listLines(requestId, client = pool) {
  const { rows } = await client.query(
    `SELECT ${LINE_VIEW} FROM wage_request_lines l ${LINE_JOINS} WHERE l.wage_request_id = $1 ORDER BY l.seq`,
    [requestId],
  );
  return rows;
}

async function findLine(id, client = pool, { lock = false } = {}) {
  const { rows } = await client.query(
    `SELECT ${LINE_COLUMNS} FROM wage_request_lines WHERE id = $1 ${lock ? 'FOR UPDATE' : ''}`, [id],
  );
  return rows[0] || null;
}

async function findLineView(id, client = pool) {
  const { rows } = await client.query(`SELECT ${LINE_VIEW} FROM wage_request_lines l ${LINE_JOINS} WHERE l.id = $1`, [id]);
  return rows[0] || null;
}

async function updateLine(client, id, patch) {
  const params = [id];
  const sets = buildSets('wage_request_lines', LINE_PATCHABLE, patch, params);
  if (!sets.length) return findLine(id, client);
  const { rows } = await client.query(
    `UPDATE wage_request_lines SET ${sets.join(', ')}, updated_at = NOW() WHERE id = $1 RETURNING ${LINE_COLUMNS}`,
    params,
  );
  return rows[0] || null;
}

/**
 * The request was approved (paid, or cash only): Cropsify lines are queued for
 * payout now, cash lines become due from the manager.
 */
async function releaseLines(client, requestId) {
  const { rows } = await client.query(
    `UPDATE wage_request_lines
        SET payout_status = CASE WHEN pay_method = 'cash' THEN 'cash_due' ELSE 'queued' END,
            next_attempt_at = CASE WHEN pay_method = 'cash' THEN NULL ELSE NOW() END,
            updated_at = NOW()
      WHERE wage_request_id = $1 AND payout_status = 'waiting'
      RETURNING id, pay_method, worker_user_id`,
    [requestId],
  );
  return rows;
}

async function cancelLines(client, requestId) {
  await client.query(
    `UPDATE wage_request_lines SET payout_status = 'cancelled', updated_at = NOW()
      WHERE wage_request_id = $1 AND payout_status = 'waiting'`,
    [requestId],
  );
}

/** Lines the engine should move on now. */
async function dueLines(ownerIds = null, limit = 50) {
  const { rows } = await query(
    `SELECT l.id FROM wage_request_lines l JOIN wage_requests r ON r.id = l.wage_request_id
      WHERE ((l.payout_status IN ('queued','on_hold') AND l.next_attempt_at <= NOW())
             OR l.payout_status = 'processing')
        AND ($1::uuid[] IS NULL OR r.owner_id = ANY($1))
      ORDER BY l.next_attempt_at NULLS FIRST, l.created_at
      LIMIT $2`,
    [ownerIds, limit],
  );
  return rows.map((r) => r.id);
}

/** A worker's lines waiting on their account (none, flagged, or failed on a bad one). */
async function linesWaitingForAccount(userId, client = pool) {
  const { rows } = await client.query(
    `SELECT ${LINE_COLUMNS} FROM wage_request_lines
      WHERE worker_user_id = $1 AND pay_method = 'cropsify'
        AND (payout_status = 'on_hold'
             OR (payout_status = 'failed' AND issue IN ('payout_failed','no_account')
                 AND issue_resolved_at IS NULL))
      FOR UPDATE`,
    [userId],
  );
  return rows;
}

/** A worker's own lines, newest first: what they were paid and how. */
async function linesForWorker(userId, limit = 50) {
  const { rows } = await query(
    `SELECT ${LINE_VIEW} FROM wage_request_lines l ${LINE_JOINS}
      WHERE l.worker_user_id = $1 AND r.status IN ('submitted','approved')
      ORDER BY r.period_end DESC, l.created_at DESC
      LIMIT $2`,
    [userId, limit],
  );
  return rows;
}

// ---------------------------------------------------------------------------
// The admin's queue: lines whose landowner has paid
// ---------------------------------------------------------------------------

const ADMIN_VIEWS = {
  attention: 'l.issue IS NOT NULL AND l.issue_resolved_at IS NULL',
  in_progress: "l.payout_status IN ('queued','on_hold','processing') AND (l.issue IS NULL OR l.issue_resolved_at IS NOT NULL)",
  completed: "l.payout_status IN ('sent','manual','cash_paid')",
  cash: "l.pay_method = 'cash' AND l.payout_status IN ('cash_due','cash_paid')",
  awaiting: "r.status = 'submitted'",
  all: 'TRUE',
};

async function adminList({ view = 'all', search = '', limit = 50, offset = 0 }) {
  const where = [ADMIN_VIEWS[view] || 'TRUE'];
  const params = [];
  if (search) {
    params.push(`%${search}%`);
    where.push(`(r.ref ILIKE $${params.length} OR l.worker_name ILIKE $${params.length}
                 OR m.full_name ILIKE $${params.length} OR o.full_name ILIKE $${params.length}
                 OR p.name ILIKE $${params.length} OR l.payout_ref ILIKE $${params.length})`);
  }
  params.push(limit, offset);
  const { rows } = await query(
    `SELECT ${LINE_VIEW}, COUNT(*) OVER() AS total_count
       FROM wage_request_lines l ${LINE_JOINS}
      WHERE ${where.join(' AND ')}
      ORDER BY (l.issue IS NOT NULL AND l.issue_resolved_at IS NULL) DESC, l.created_at DESC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  return { rows, total: rows[0] ? Number(rows[0].total_count) : 0 };
}

async function adminCounts() {
  const { rows } = await query(
    `SELECT ${Object.entries(ADMIN_VIEWS).map(([k, f]) => `COUNT(*) FILTER (WHERE ${f})::int AS ${k}`).join(', ')},
            COALESCE(SUM(l.amount_pkr) FILTER (WHERE l.pay_method = 'cropsify' AND r.collect_status = 'paid'), 0)::numeric AS collected_pkr,
            COALESCE(SUM(l.amount_pkr) FILTER (WHERE l.payout_status IN ('sent','manual')), 0)::numeric AS paid_out_pkr,
            COALESCE(SUM(l.amount_pkr) FILTER (
              WHERE l.pay_method = 'cropsify' AND r.collect_status = 'paid'
                AND l.payout_status NOT IN ('sent','manual')), 0)::numeric AS held_pkr
       FROM wage_request_lines l JOIN wage_requests r ON r.id = l.wage_request_id`,
  );
  return rows[0];
}

/** Requests with money that arrived for a replaced checkout. */
async function openRequestIssues() {
  const { rows } = await query(
    `SELECT ${REQUEST_VIEW} FROM wage_requests r ${REQUEST_JOINS}
      WHERE r.issue IS NOT NULL AND r.issue_resolved_at IS NULL
      ORDER BY r.issue_opened_at`,
  );
  return rows;
}

// ---------------------------------------------------------------------------
// Events
// ---------------------------------------------------------------------------

async function hasEvent(client, requestId, event) {
  const { rows } = await client.query(
    'SELECT 1 FROM wage_events WHERE wage_request_id = $1 AND event = $2 LIMIT 1', [requestId, event],
  );
  return rows.length > 0;
}

async function addEvent(client, requestId, lineId, { actor, actorId = null, event, message = null, detail = null }) {
  await client.query(
    `INSERT INTO wage_events (wage_request_id, line_id, actor, actor_id, event, message, detail)
     VALUES ($1,$2,$3,$4,$5,$6,$7)`,
    [requestId, lineId, actor, actorId, event, message, detail ? JSON.stringify(detail) : null],
  );
}

/** A request's timeline; with `lineId`, the request-wide events and that line's own. */
async function listEvents(requestId, lineId = null) {
  const { rows } = await query(
    `SELECT ev.id, ev.line_id, l.worker_name, ev.actor, ev.actor_id, u.full_name AS actor_name,
            ev.event, ev.message, ev.detail, ev.created_at
       FROM wage_events ev
       LEFT JOIN users u ON u.id = ev.actor_id
       LEFT JOIN wage_request_lines l ON l.id = ev.line_id
      WHERE ev.wage_request_id = $1 AND ($2::uuid IS NULL OR ev.line_id IS NULL OR ev.line_id = $2)
      ORDER BY ev.id`,
    [requestId, lineId],
  );
  return rows;
}

module.exports = {
  parcelInfo, lockParcel, personOf, overlappingLines, unpaidDays, openRequestFor,
  insertRequest, insertLine, findRequest, findRequestByCheckoutRef, findRequestByTracker,
  updateRequest, settleCollection, noteCollection, stalePendingCollections, findRequestView, listRequests,
  listLines, findLine, findLineView, updateLine, releaseLines, cancelLines, dueLines,
  linesWaitingForAccount, linesForWorker,
  ADMIN_VIEWS, adminList, adminCounts, openRequestIssues,
  hasEvent, addEvent, listEvents,
};
