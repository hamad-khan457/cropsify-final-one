/**
 * How a wage request and its lines read to people: one status code and a
 * label for each, from the request's state, the checkout, the payout leg and
 * the worker's word. Pure functions, shared by the services and the admin.
 *
 * The phone shows workers the status CODE through its own Urdu strings — the
 * English labels here are for the landowner, the manager and the admin.
 */
const accounts = require('../payouts/payout.accounts.service');

const num = (v) => Number(v);

const LINE_ISSUE_LABELS = {
  payout_failed: 'Payout failed',
  no_account: 'No payout account',
  not_received: 'Worker says not received',
  account_flagged: 'Account flagged — held for review',
};

/**
 * awaiting_approval · awaiting_payment · sending · needs_account · held ·
 * on_hold · needs_attention · sent · received · disputed · cash_due ·
 * cash_paid · cancelled
 */
function lineStatus(l) {
  // Who pays: the landowner approves and pays, or the manager pays directly.
  const payer = l.paid_by === 'manager' ? 'manager' : 'landowner';
  const openIssue = l.issue && !l.issue_resolved_at;
  if (l.payout_status === 'cancelled' || ['rejected', 'withdrawn'].includes(l.request_status)) {
    return ['cancelled', 'Not paid — the request was closed'];
  }
  const delivered = (label) => {
    if (openIssue && l.issue === 'not_received') return ['disputed', 'Worker reported it has not arrived'];
    if (l.received_at) return ['received', 'Received by the worker'];
    return label;
  };
  if (l.pay_method === 'cash') {
    if (l.payout_status === 'cash_due') return ['cash_due', 'Approved — the manager pays it in cash'];
    if (l.payout_status === 'cash_paid') return delivered(['cash_paid', 'Paid in cash — waiting for the worker to confirm']);
    return ['awaiting_approval', `Waiting for the ${payer}`];
  }
  switch (l.payout_status) {
    case 'waiting':
      return l.collect_status === 'pending'
        ? ['awaiting_payment', `Waiting for the ${payer}’s payment`]
        : ['awaiting_approval', `Waiting for the ${payer}`];
    case 'queued':
    case 'processing':
      return ['sending', 'Paid — being sent to the worker'];
    case 'on_hold':
      if (openIssue && l.issue === 'no_account') return ['needs_account', 'Paid — waiting for the worker’s payout details'];
      if (openIssue && l.issue === 'account_flagged') return ['held', 'Paid — held while Cropsify support checks the account'];
      return ['on_hold', 'Paid — new payout details are in their safety hold'];
    case 'failed':
      return ['needs_attention', 'Paid — the payout failed, Cropsify support is on it'];
    case 'sent':
      return delivered(['sent', 'Sent to the worker']);
    case 'manual':
      return delivered(['sent', 'Sent by Cropsify support']);
    default:
      return ['awaiting_approval', `Waiting for the ${payer}`];
  }
}

function presentLine(l) {
  if (!l) return null;
  const [status, statusLabel] = lineStatus(l);
  const deliverable = ['sent', 'manual', 'cash_paid'].includes(l.payout_status);
  const openDispute = l.issue === 'not_received' && !l.issue_resolved_at;
  return {
    id: l.id,
    seq: l.seq,
    requestId: l.wage_request_id,
    ref: l.ref,
    periodStart: l.period_start,
    periodEnd: l.period_end,
    parcelId: l.parcel_id,
    parcelName: l.parcel_name,
    ownerName: l.owner_name,
    managerName: l.manager_name,
    workerId: l.worker_id,
    workerName: l.worker_name,
    workerLinked: Boolean(l.worker_user_id),
    days: { present: l.days_present, late: l.days_late, absent: l.days_absent, leave: l.days_leave },
    dailyWagePkr: num(l.daily_wage_pkr),
    lateDeductionPct: num(l.late_deduction_pct),
    earnedPkr: num(l.earned_pkr),
    adjustmentPkr: num(l.adjustment_pkr),
    adjustmentReason: l.adjustment_reason,
    amountPkr: num(l.amount_pkr),
    payMethod: l.pay_method,
    flags: accounts.presentFlags(l.account_flags || []),
    status,
    statusLabel,
    payout: {
      status: l.payout_status,
      provider: l.payout_provider,
      ref: l.payout_ref,
      attempts: l.payout_attempts,
      nextAttemptAt: l.next_attempt_at,
      message: l.payout_message,
      sentAt: l.sent_at,
      account: l.account_last4
        ? {
          method: l.account_method,
          methodLabel: accounts.METHODS[l.account_method] || l.account_method,
          accountTitle: l.account_title,
          masked: `•••• ${l.account_last4}`,
          bankName: l.bank_name,
        }
        : null,
    },
    cashPaidAt: l.cash_paid_at,
    receivedAt: l.received_at,
    dispute: l.disputed_at ? { at: l.disputed_at, note: l.dispute_note } : null,
    issue: l.issue
      ? {
        type: l.issue, label: LINE_ISSUE_LABELS[l.issue], openedAt: l.issue_opened_at,
        resolvedAt: l.issue_resolved_at, resolution: l.resolution, note: l.resolution_note,
        open: !l.issue_resolved_at,
      }
      : null,
    manualReference: l.manual_reference,
    manualSlipId: l.manual_slip_id,
    createdAt: l.created_at,
    canConfirm: deliverable && !l.received_at,
    canDispute: deliverable && !l.received_at && !openDispute,
  };
}

/**
 * awaiting_approval · awaiting_payment · payment_failed · approved · completed ·
 * rejected · withdrawn
 */
function requestStatus(r, lines = null) {
  if (r.status === 'rejected') return ['rejected', 'Rejected by the landowner'];
  if (r.status === 'withdrawn') return ['withdrawn', 'Withdrawn by the manager'];
  if (r.status === 'submitted') {
    if (r.collect_status === 'pending') return ['awaiting_payment', 'Waiting for Safepay to confirm the payment'];
    if (r.collect_status === 'failed') return ['payment_failed', 'The payment did not go through — pay again'];
    return ['awaiting_approval', r.paid_by === 'manager' ? 'Waiting for the manager to pay' : 'Waiting for the landowner'];
  }
  const done = lines && lines.length && lines.every((l) => ['sent', 'manual', 'cash_paid'].includes(l.payout_status));
  if (done) return ['completed', 'Every worker has been paid'];
  return ['approved', r.paid_by === 'manager' ? 'Paid — being sent to the worker' : 'Approved — workers are being paid'];
}

/**
 * A request for one reader. `role` decides what they may do with it: the
 * payer (`paid_by`) pays; the landowner rejects one they were asked to pay;
 * the manager withdraws.
 */
function presentRequest(r, { lines = null, role = null, inAppPayments = true } = {}) {
  if (!r) return null;
  const [status, statusLabel] = requestStatus(r, lines);
  const open = r.status === 'submitted';
  const paying = r.collect_status === 'pending';
  const paidBy = r.paid_by === 'manager' ? 'manager' : 'landowner';
  return {
    id: r.id,
    ref: r.ref,
    parcelId: r.parcel_id,
    parcelName: r.parcel_name,
    ownerName: r.owner_name,
    managerName: r.manager_name,
    periodStart: r.period_start,
    periodEnd: r.period_end,
    note: r.note,
    cropsifyPkr: num(r.cropsify_pkr),
    cashPkr: num(r.cash_pkr),
    totalPkr: num(r.total_pkr),
    status,
    statusLabel,
    rejectReason: r.reject_reason,
    decidedAt: r.decided_at,
    collect: {
      status: r.collect_status, at: r.collected_at, code: r.collect_code, message: r.collect_message,
      openedAt: r.checkout_opened_at,
    },
    workerCount: r.line_count ?? (lines ? lines.length : null),
    receivedCount: r.received_count ?? null,
    openIssues: r.open_issues ?? null,
    issue: r.issue
      ? { type: r.issue, openedAt: r.issue_opened_at, resolvedAt: r.issue_resolved_at,
        note: r.resolution_note, open: !r.issue_resolved_at }
      : null,
    lines: lines ? lines.map(presentLine) : undefined,
    createdAt: r.created_at,
    paidBy,
    settlesWorker: Boolean(r.settles_worker),
    // What this reader may do now.
    canApprove: role === paidBy && open && !paying && (num(r.cropsify_pkr) === 0 || inAppPayments),
    canCheckPayment: ['landowner', 'manager'].includes(role) && paying,
    canReject: role === 'landowner' && paidBy === 'landowner' && open,
    canWithdraw: role === 'manager' && open,
  };
}

module.exports = { LINE_ISSUE_LABELS, lineStatus, presentLine, requestStatus, presentRequest };
