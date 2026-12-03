/**
 * Paying a manager through Cropsify — the marketplace model.
 *
 *   1. Collection. The landowner taps Pay. The server works out the amount
 *      (salary owed + approved own-pocket expenses), opens a Safepay checkout
 *      for it, and the app opens the link. Only Safepay's answer, asked by the
 *      server, makes it paid — when the browser comes back, when the app asks,
 *      from a webhook, or from the job. Paid, the salary is recorded as paid,
 *      the expenses as repaid, and (for "Pay & remove") the manager removed.
 *   2. Payout. Cropsify sends the money to the manager's payout account
 *      (payout.provider). It is tried once. If the rail fails, the engine waits
 *      PAYOUT_RETRY_MINUTES (30), asks the rail whether that try arrived after
 *      all, and only if it did not, tries once more; a second failure, or an
 *      account that does not exist, goes to the admin. Sent, both sides are told.
 *   3. Issues. Anything that cannot finish by itself — no account, a payout
 *      that failed for good, a manager who says it never arrived, money that
 *      arrived for a checkout already replaced — opens an issue for the admin
 *      (payouts.admin.service): retry, pay by hand with a slip, or close it.
 *
 * Every step writes an event, so the timeline is the record. A transfer row is
 * locked while the engine moves it, so a payout is never sent twice when the
 * job and a request reach it together.
 */
const crypto = require('crypto');
const repo = require('./payouts.repository');
const provider = require('./payout.provider');
const leg = require('./payout.leg');
const accounts = require('./payout.accounts.service');
// The module, not destructured, so the tests can stand in for Safepay.
const safepay = require('../billing/safepay.provider');
const notifications = require('../notifications/notification.service');
const { transaction } = require('../../config/database');

// One try; if it fails, wait, ask the network whether that try arrived after
// all, and only then send once more. A second failure goes to the admin.
const { MAX_ATTEMPTS } = leg;
// A checkout Safepay has no record of after this long never reached it.
const UNKNOWN_GIVE_UP_MS = 10 * 60 * 1000;
// A checkout nobody finished within a day is closed as failed.
const PENDING_GIVE_UP_MS = 24 * 60 * 60 * 1000;
// The job asks Safepay about a pending checkout once it is this old.
const STALE_AFTER_SECONDS = 60;

const pkr = (n) => `Rs ${Number(n).toLocaleString('en-US', { maximumFractionDigits: 2 })}`;
const paisa = (n) => Math.round(Number(n) * 100);
const round2 = (n) => Math.round(Number(n) * 100) / 100;

function httpError(statusCode, message, extra = {}) {
  return Object.assign(new Error(message), { statusCode, ...extra });
}

const notFound = () => httpError(404, 'Payment not found');

/** yyyyMMddHHmmss in Pakistan time (UTC+5, no daylight saving). */
function pktStamp(d) {
  const t = new Date(d.getTime() + 5 * 60 * 60 * 1000);
  const p = (n) => String(n).padStart(2, '0');
  return `${t.getUTCFullYear()}${p(t.getUTCMonth() + 1)}${p(t.getUTCDate())}`
    + `${p(t.getUTCHours())}${p(t.getUTCMinutes())}${p(t.getUTCSeconds())}`;
}

/** Our order id: M + PKT timestamp + 5 random digits (20 characters). */
function newRef(now = new Date()) {
  return `M${pktStamp(now)}${String(crypto.randomInt(0, 100000)).padStart(5, '0')}`;
}

/** Where Safepay sends the browser back to. */
function returnUrl(kind, ref) {
  const base = (process.env.PUBLIC_URL || 'http://localhost:5000').replace(/\/+$/, '');
  return `${base}/api/v1/payouts/safepay/${kind}/${encodeURIComponent(ref)}`;
}

function inAppEnabled() {
  return safepay.isConfigured() && provider.isConfigured();
}

// ---------------------------------------------------------------------------
// Presenting
// ---------------------------------------------------------------------------

const ISSUE_LABELS = {
  payout_failed: 'Payout failed',
  no_account: 'No payout account',
  not_received: 'Manager says not received',
  late_payment: 'Paid after the checkout was replaced',
};

/**
 * One status a person can read, from the two legs and the manager's word.
 *  awaiting_payment · payment_failed · sending · needs_account · on_hold ·
 *  needs_attention · sent · received · disputed
 */
function overallStatus(t) {
  if (t.collect_status === 'pending') return ['awaiting_payment', 'Waiting for the landowner’s payment'];
  if (t.collect_status === 'failed') return ['payment_failed', 'The landowner’s payment did not go through'];
  const openIssue = t.issue && !t.issue_resolved_at;
  if (t.payout_status === 'sent' || t.payout_status === 'manual') {
    if (openIssue && t.issue === 'not_received') return ['disputed', 'Manager reported it has not arrived'];
    if (t.received_at) return ['received', 'Received by the manager'];
    return ['sent', t.payout_status === 'manual' ? 'Sent by Cropsify support' : 'Sent to the manager'];
  }
  if (t.payout_status === 'failed') return ['needs_attention', 'Paid — the payout failed, Cropsify support is on it'];
  if (t.payout_status === 'on_hold') {
    return openIssue && t.issue === 'no_account'
      ? ['needs_account', 'Paid — waiting for the manager’s payout details']
      : ['on_hold', 'Paid — new payout details are in their safety hold'];
  }
  return ['sending', 'Paid — being sent to the manager'];
}

function present(t) {
  if (!t) return null;
  const [status, statusLabel] = overallStatus(t);
  return {
    id: t.id,
    ref: t.ref,
    kind: t.kind,
    assignmentId: t.assignment_id,
    parcelId: t.parcel_id,
    parcelName: t.parcel_name,
    ownerName: t.owner_name,
    managerName: t.manager_name,
    salaryPkr: Number(t.salary_pkr),
    reimbursementPkr: Number(t.reimbursement_pkr),
    amountPkr: Number(t.amount_pkr),
    status,
    statusLabel,
    collect: {
      status: t.collect_status, at: t.collected_at, code: t.collect_code, message: t.collect_message,
    },
    payout: {
      status: t.payout_status,
      provider: t.payout_provider,
      ref: t.payout_ref,
      attempts: t.payout_attempts,
      nextAttemptAt: t.next_attempt_at,
      message: t.payout_message,
      sentAt: t.sent_at,
      account: t.account_last4
        ? {
          method: t.account_method,
          methodLabel: accounts.METHODS[t.account_method] || t.account_method,
          accountTitle: t.account_title,
          masked: `•••• ${t.account_last4}`,
          bankName: t.bank_name,
        }
        : null,
    },
    receivedAt: t.received_at,
    dispute: t.disputed_at ? { at: t.disputed_at, note: t.dispute_note } : null,
    issue: t.issue
      ? {
        type: t.issue, label: ISSUE_LABELS[t.issue], openedAt: t.issue_opened_at,
        resolvedAt: t.issue_resolved_at, resolution: t.resolution, note: t.resolution_note,
        open: !t.issue_resolved_at,
      }
      : null,
    manualReference: t.manual_reference,
    manualSlipId: t.manual_slip_id,
    createdAt: t.created_at,
    // What the manager may do about it.
    canConfirm: ['sent', 'manual'].includes(t.payout_status) && !t.received_at,
    canDispute: ['sent', 'manual'].includes(t.payout_status) && !t.received_at
      && !(t.issue === 'not_received' && !t.issue_resolved_at),
  };
}

async function view(id, client) {
  return present(await repo.findView(id, client));
}

// ---------------------------------------------------------------------------
// What the pay screens show beside salary (called by manager.pay.service)
// ---------------------------------------------------------------------------

function presentReimbursement(e) {
  return {
    expenseId: e.id,
    category: e.category,
    amountPkr: Number(e.amount_pkr),
    description: e.description,
    approvedAt: e.reviewed_at,
    status: e.reimbursed_at ? 'repaid' : e.reimbursement_transfer_id ? 'in_payment' : 'owed',
    repaidAt: e.reimbursed_at,
    repaidMethod: e.reimbursed_method,
  };
}

/**
 * Reimbursements, transfers and the manager's payout account for one
 * assignment. `forOwner`: the landowner sees whether the manager has an
 * account, never its number.
 */
async function payExtras(assignment) {
  const [history, transfers, account] = await Promise.all([
    repo.reimbursementHistory(assignment.parcel_id, assignment.manager_id),
    repo.listForAssignment(assignment.id),
    repo.currentAccount(assignment.manager_id),
  ]);
  const owed = history.filter((e) => !e.reimbursed_at && !e.reimbursement_transfer_id);
  return {
    reimbursements: {
      owedPkr: round2(owed.reduce((s, e) => s + Number(e.amount_pkr), 0)),
      items: history.map(presentReimbursement),
    },
    transfers: transfers.map(present),
    payoutAccount: accounts.present(account),
    inAppPayments: inAppEnabled(),
  };
}

// ---------------------------------------------------------------------------
// Hooks for the offline paths in manager.pay.service (inside its transaction)
// ---------------------------------------------------------------------------

async function reimbursementsOwed(client, parcelId, managerId) {
  const rows = await repo.outstandingReimbursements(parcelId, managerId, client);
  return round2(rows.reduce((s, e) => s + Number(e.amount_pkr), 0));
}

/** A settlement paid outside the app repays the expenses too. Returns the total. */
async function markReimbursedOffline(client, parcelId, managerId, method) {
  const rows = await repo.markReimbursedOffline(client, parcelId, managerId, method);
  return round2(rows.reduce((s, e) => s + Number(e.amount_pkr), 0));
}

/**
 * Before anything else changes what is owed: ask Safepay about checkouts still
 * open on this assignment, and close any that are still unpaid, so one sum is
 * never paid twice — once by checkout, once by hand.
 */
async function closeOpenCheckouts(assignmentId, reason) {
  for (const t of await repo.openCheckouts(assignmentId)) {
    const result = await settlePending(t);
    if (result.status !== 'paid' && result.status !== 'failed') {
      await onCollectFailed(t, { status: 'failed', code: 'SUPERSEDED', message: reason });
    }
  }
}

// ---------------------------------------------------------------------------
// Leg 1 — the landowner pays Cropsify
// ---------------------------------------------------------------------------

/**
 * Open a Safepay checkout for everything owed to this manager on this parcel.
 * kind 'settlement' removes the manager once it is paid; with nothing owed it
 * removes them straight away.
 */
async function startCheckout(userId, assignmentId, { kind = 'payment' } = {}) {
  if (!inAppEnabled()) {
    throw Object.assign(httpError(503, 'Paying through Cropsify is not set up on this server yet'), { expose: true });
  }
  const pay = require('../managers/manager.pay.service');
  await pay.assertOwner(userId, assignmentId);
  await closeOpenCheckouts(assignmentId, 'Replaced by a newer checkout');

  const created = await transaction(async (client) => {
    const a = await pay.lockOwnedAssignment(client, userId, assignmentId);
    if (!a.is_active) throw httpError(409, 'This manager no longer manages the parcel');
    const salary = await pay.owedSalary(client, a.id);
    const expenses = await repo.outstandingReimbursements(a.parcel_id, a.manager_id, client, { lock: true });
    const reimbursement = round2(expenses.reduce((s, e) => s + Number(e.amount_pkr), 0));
    if (salary + reimbursement <= 0) {
      if (kind === 'settlement') {
        await pay.revokeAssignment(client, a.id);
        return { removedWithoutPayment: true, managerId: a.manager_id, parcelName: a.parcel_name, parcelId: a.parcel_id };
      }
      throw Object.assign(httpError(422, 'Nothing is owed right now — salary is earned day by day.'),
        { errors: [{ field: 'amountPkr', message: 'Nothing is owed right now' }] });
    }
    const t = await repo.insertTransfer(client, {
      ref: newRef(), assignmentId: a.id, parcelId: a.parcel_id, ownerId: a.owner_id, managerId: a.manager_id,
      kind, salaryPkr: salary, reimbursementPkr: reimbursement,
    });
    await repo.reserveReimbursements(client, expenses.map((e) => e.id), t.id);
    await repo.addEvent(client, t.id, {
      actor: 'landowner', actorId: userId, event: 'checkout_opened',
      message: `Started paying ${pkr(t.amount_pkr)}`
        + (kind === 'settlement' ? ' to settle and remove the manager' : ''),
      detail: { salaryPkr: salary, reimbursementPkr: reimbursement, expenseIds: expenses.map((e) => e.id) },
    });
    return { transfer: t };
  });

  if (created.removedWithoutPayment) {
    await notifications.notify(created.managerId, 'manager_unassigned', {
      title: `You no longer manage ${created.parcelName}`, body: 'Nothing was owed.',
      entityType: 'parcel', entityId: created.parcelId,
    });
    return { transfer: null, checkoutUrl: null, removed: true };
  }

  const t = created.transfer;
  let checkout;
  try {
    checkout = await safepay.createCheckout({
      txnRefNo: t.ref,
      amountPkr: Number(t.amount_pkr),
      redirectUrl: returnUrl('return', t.ref),
      cancelUrl: returnUrl('cancel', t.ref),
    });
  } catch (err) {
    console.error('[payouts] Safepay checkout could not be opened', { ref: t.ref, message: err.message });
    await onCollectFailed(t, { status: 'failed', code: null, message: 'Could not open the Safepay checkout' });
    throw Object.assign(httpError(502, 'Safepay is not answering right now — please try again in a minute'),
      { expose: true });
  }
  await transaction(async (client) => {
    await repo.update(client, t.id, { collectRef: checkout.tracker });
    await repo.addEvent(client, t.id, {
      actor: 'safepay', event: 'checkout_ready', message: 'Safepay checkout opened', detail: { tracker: checkout.tracker },
    });
  });
  return { transfer: await view(t.id), checkoutUrl: checkout.checkoutUrl, removed: false };
}

/**
 * Ask Safepay how an open checkout went, and settle it. Unknown for too long,
 * or unfinished for a day, closes it as failed.
 */
async function settlePending(t, { notifyFailure = false } = {}) {
  let result = t.collect_ref && safepay.isConfigured()
    ? await safepay.inquire(t.collect_ref, paisa(t.amount_pkr))
    : { status: 'unknown', code: 'NOT_FOUND', message: 'The payment never reached Safepay' };
  const age = Date.now() - new Date(t.created_at).getTime();
  if (result.status === 'unknown' && result.code && age > UNKNOWN_GIVE_UP_MS) {
    result = { ...result, status: 'failed', message: 'Safepay has no record of this payment' };
  } else if (result.status !== 'paid' && result.status !== 'failed' && age > PENDING_GIVE_UP_MS) {
    result = { ...result, status: 'failed', message: 'The checkout was not completed in time' };
  }
  if (result.status === 'paid') await onCollected(t.id, result);
  else if (result.status === 'failed') await onCollectFailed(t, result, { notifyFailure });
  else if (result.status === 'pending') await repo.noteCollection(t.id, result);
  return result;
}

async function onCollectFailed(t, result, { notifyFailure = false } = {}) {
  const changed = await transaction(async (client) => {
    const row = await repo.settleCollection(client, t.id, result);
    if (!row) return null;
    await repo.releaseReimbursements(client, t.id);
    await repo.addEvent(client, t.id, {
      actor: result.code === 'SUPERSEDED' || result.code === 'CANCELLED' ? 'landowner' : 'safepay',
      event: 'payment_failed', message: result.message || 'The payment did not go through',
      detail: { code: result.code || null },
    });
    return row;
  });
  if (changed && notifyFailure) {
    await notifications.notify(changed.owner_id, 'payout_payment_failed', {
      title: `Your payment of ${pkr(changed.amount_pkr)} did not go through`,
      body: `${result.message ? `${result.message}. ` : ''}Nothing was charged — you can pay again from the manager’s page.`,
      entityType: 'manager_transfer', entityId: changed.id,
    });
  }
  return changed;
}

/** Safepay confirmed the landowner's payment: record it, then start the payout. */
async function onCollected(id, result) {
  const pay = require('../managers/manager.pay.service');
  const done = await transaction(async (client) => {
    const t = await repo.settleCollection(client, id, { status: 'paid', code: result.code, message: null });
    if (!t) return null;
    if (Number(t.salary_pkr) > 0) {
      await pay.recordTransferPayment(client, {
        assignmentId: t.assignment_id, parcelId: t.parcel_id, managerId: t.manager_id,
        amountPkr: Number(t.salary_pkr), isSettlement: t.kind === 'settlement', transferId: t.id,
        recordedBy: t.owner_id, note: `Paid through Cropsify (${t.ref})`,
      });
    }
    await repo.markReimbursedByTransfer(client, t.id);
    await repo.addEvent(client, t.id, {
      actor: 'safepay', event: 'payment_received',
      message: `Safepay confirmed the landowner paid ${pkr(t.amount_pkr)}`, detail: { code: result.code },
    });
    let removed = false;
    if (t.kind === 'settlement') {
      removed = Boolean(await pay.revokeAssignment(client, t.assignment_id));
      if (removed) {
        await repo.addEvent(client, t.id, {
          actor: 'system', event: 'manager_removed', message: 'Settled in full — the manager was removed from the parcel',
        });
      }
    }
    await repo.addEvent(client, t.id, { actor: 'system', event: 'payout_queued', message: 'Payout to the manager queued' });
    return { t, removed };
  });
  if (!done) return;

  const { t, removed } = done;
  const v = await repo.findView(t.id);
  const account = await repo.currentAccount(t.manager_id);
  await notifications.notify(t.owner_id, 'payout_collected', {
    title: `Paid ${pkr(t.amount_pkr)} — Cropsify is sending it to ${v.manager_name}`,
    body: removed ? `${v.manager_name} has been settled and removed from ${v.parcel_name}.` : 'You will be told when it reaches them.',
    entityType: 'manager_transfer', entityId: t.id,
  });
  await notifications.notify(t.manager_id, 'payout_incoming', {
    title: `${v.owner_name} paid you ${pkr(t.amount_pkr)}`,
    body: account
      ? `It is on its way to your ${accounts.METHODS[account.method]} •••• ${account.account_last4}.`
      : 'Add your payout details in My pay so Cropsify can send it to you.',
    entityType: 'manager_transfer', entityId: t.id,
  });
  if (removed) {
    await notifications.notify(t.manager_id, 'manager_unassigned', {
      title: `You no longer manage ${v.parcel_name}`,
      body: `Your account was settled: ${pkr(t.amount_pkr)}.`,
      entityType: 'parcel', entityId: t.parcel_id,
    });
  }
  await advanceSafely(t.id);
}

// ---------------------------------------------------------------------------
// Leg 2 — Cropsify pays the manager
// ---------------------------------------------------------------------------

async function advanceSafely(id) {
  try {
    return await advance(id);
  } catch (err) {
    console.error('[payouts] could not move payout on', { id, message: err.message });
    return null;
  }
}

/**
 * Move one payout on, as far as it can go now (payout.leg — shared with the
 * workers' wage payouts). The row is locked for the whole step, including the
 * call to the rail, so no two callers send it twice. Returns what happened,
 * for the caller and the job's tally.
 */
async function advance(id) {
  const out = await transaction(async (client) => {
    const t = await repo.findTransfer(id, client, { lock: true });
    if (!t) return { outcome: 'missing' };
    const r = await leg.step(client, t, {
      recipientId: t.manager_id,
      who: 'manager',
      reference: (attempt) => `${t.ref}-${attempt}`,
      amountPkr: Number(t.amount_pkr),
      update: (patch) => repo.update(client, t.id, patch),
      addEvent: (ev) => repo.addEvent(client, t.id, ev),
    });
    if (r.notify) r.t = await repo.findView(t.id, client);
    return r;
  });

  await tell(out);
  return out.outcome;
}

/** Notifications for what advance() did, after its transaction committed. */
async function tell(out) {
  if (!out.notify || !out.t) return;
  const t = out.t;
  if (out.notify === 'sent') {
    const where = `${accounts.METHODS[t.account_method]} •••• ${t.account_last4}`;
    await notifications.notify(t.manager_id, 'payout_sent', {
      title: `${pkr(t.amount_pkr)} sent to your ${where}`,
      body: `From ${t.owner_name ?? 'your landowner'} for ${t.parcel_name ?? 'your parcel'}. Reference ${t.payout_ref}. `
        + 'Tap “Received” in My pay once you see it.',
      entityType: 'manager_transfer', entityId: t.id,
    });
    await notifications.notify(t.owner_id, 'payout_sent', {
      title: `${t.manager_name ?? 'Your manager'} has been paid ${pkr(t.amount_pkr)}`,
      body: `Delivered to their ${where}.`,
      entityType: 'manager_transfer', entityId: t.id,
    });
  } else if (out.notify === 'no_account') {
    const v = await repo.findView(t.id);
    await notifications.notify(t.manager_id, 'payout_issue', {
      title: `Add your payout details to receive ${pkr(t.amount_pkr)}`,
      body: `${v.owner_name} has paid. Add your Easypaisa, JazzCash, Raast ID or bank account in My pay.`,
      entityType: 'manager_transfer', entityId: t.id,
    });
  } else if (out.notify === 'failed') {
    await notifications.notify(t.manager_id, 'payout_issue', {
      title: `We could not send ${pkr(t.amount_pkr)} to your account`,
      body: `${out.reason || 'The payout failed'}. Check your payout details in My pay — Cropsify support has been told.`,
      entityType: 'manager_transfer', entityId: t.id,
    });
    await notifications.notify(t.owner_id, 'payout_issue', {
      title: `The payout to ${t.manager_name} is delayed`,
      body: 'Your payment is safe with Cropsify. Our support team is resolving it — nothing for you to do.',
      entityType: 'manager_transfer', entityId: t.id,
    });
  }
}

/** The manager saved an account: wake their payouts that were waiting for one. */
async function onAccountSaved(managerId) {
  const ids = await transaction(async (client) => {
    const rows = await repo.waitingForAccount(managerId, client);
    for (const t of rows) {
      const openIssue = t.issue && !t.issue_resolved_at;
      await repo.update(client, t.id, {
        payoutStatus: 'queued', nextAttemptAt: { now: true },
        ...(t.payout_status === 'failed' ? { payoutAttempts: 0 } : {}),
        ...(openIssue ? { issueResolvedAt: { now: true }, resolution: 'auto_retried',
          resolutionNote: 'The manager updated their payout details' } : {}),
      });
      await repo.addEvent(client, t.id, {
        actor: 'manager', actorId: managerId, event: 'account_updated',
        message: 'The manager saved payout details — payout queued again',
      });
    }
    return rows.map((r) => r.id);
  });
  for (const id of ids) await advanceSafely(id);
  return ids.length;
}

// ---------------------------------------------------------------------------
// Reads and actions by the landowner and the manager
// ---------------------------------------------------------------------------

async function loadFor(userId, id) {
  const t = await repo.findTransfer(id);
  if (!t || (t.owner_id !== userId && t.manager_id !== userId)) throw notFound();
  return t;
}

/** The app asks again: Safepay for an open checkout, the rail for a payout in flight. */
async function refresh(userId, id) {
  let t = await loadFor(userId, id);
  if (t.collect_status === 'pending' && safepay.isConfigured()) await settlePending(t);
  t = await repo.findTransfer(id);
  if (['queued', 'on_hold', 'processing'].includes(t.payout_status)) await advanceSafely(id);
  return view(id);
}

async function getOne(userId, id) {
  await loadFor(userId, id);
  return { transfer: await view(id), events: await repo.listEvents(id) };
}

/** The landowner backs out of an open checkout. Safepay is asked first. */
async function cancel(userId, id) {
  const t = await loadFor(userId, id);
  if (t.owner_id !== userId) throw httpError(403, 'Only the landowner can do that');
  if (t.collect_status !== 'pending') throw httpError(409, 'This payment is no longer open');
  const result = await settlePending(t);
  if (result.status !== 'paid' && result.status !== 'failed') {
    await onCollectFailed(t, { status: 'failed', code: 'CANCELLED', message: 'You cancelled the payment' });
  }
  return view(id);
}

async function confirmReceived(managerId, id) {
  await transaction(async (client) => {
    const t = await repo.findTransfer(id, client, { lock: true });
    if (!t || t.manager_id !== managerId) throw notFound();
    if (!['sent', 'manual'].includes(t.payout_status)) throw httpError(409, 'This payment has not been sent to you yet');
    if (t.received_at) return;
    const openDispute = t.issue === 'not_received' && !t.issue_resolved_at;
    await repo.update(client, t.id, {
      receivedAt: { now: true },
      ...(openDispute ? { issueResolvedAt: { now: true }, resolution: 'confirmed_delivered',
        resolutionNote: 'The manager confirmed it arrived' } : {}),
    });
    await repo.addEvent(client, t.id, { actor: 'manager', actorId: managerId, event: 'received',
      message: 'The manager confirmed the money arrived' });
  });
  return view(id);
}

async function reportNotReceived(managerId, id, { note }) {
  const t = await transaction(async (client) => {
    const row = await repo.findTransfer(id, client, { lock: true });
    if (!row || row.manager_id !== managerId) throw notFound();
    if (!['sent', 'manual'].includes(row.payout_status)) throw httpError(409, 'This payment has not been sent to you yet');
    if (row.received_at) throw httpError(409, 'You already confirmed this payment arrived');
    if (row.issue === 'not_received' && !row.issue_resolved_at) throw httpError(409, 'You already reported this — support is looking at it');
    const text = `${note || ''}`.trim().slice(0, 500) || null;
    await repo.update(client, row.id, {
      disputedAt: { now: true }, disputeNote: text,
      issue: 'not_received', issueOpenedAt: { now: true }, issueResolvedAt: null,
      resolution: null, resolutionNote: null, resolvedBy: null,
    });
    await repo.addEvent(client, row.id, { actor: 'manager', actorId: managerId, event: 'not_received',
      message: text ? `Manager says it has not arrived: “${text}”` : 'Manager says it has not arrived' });
    await repo.addEvent(client, row.id, { actor: 'system', event: 'issue_opened', message: 'Raised to Cropsify support',
      detail: { issue: 'not_received' } });
    return repo.findView(row.id, client);
  });
  await notifications.notify(t.owner_id, 'payout_issue', {
    title: `${t.manager_name} says ${pkr(t.amount_pkr)} has not arrived`,
    body: 'Cropsify support is checking with the payout network. Nothing for you to do.',
    entityType: 'manager_transfer', entityId: t.id,
  });
  return present(t);
}

// ---------------------------------------------------------------------------
// Safepay's side: the browser coming back, and webhooks
// ---------------------------------------------------------------------------

/** The return page. Proves nothing alone: Safepay is asked about the tracker we stored. */
async function checkoutReturn(ref, { tracker, cancelled = false } = {}) {
  const t = await repo.findByRef(ref);
  if (!t) return { status: 'unknown' };
  if (tracker && t.collect_ref && tracker !== t.collect_ref) return { status: 'unknown' };
  if (t.collect_status === 'pending' && safepay.isConfigured()) {
    const result = await settlePending(t);
    if (cancelled && result.status !== 'paid') {
      await onCollectFailed(t, { status: 'failed', code: 'CANCELLED', message: 'You cancelled the payment' });
    }
  }
  const v = await repo.findView(t.id);
  return { status: v.collect_status, amountPkr: Number(v.amount_pkr), managerName: v.manager_name };
}

/**
 * Called by the billing webhook for a tracker that is not a Pro payment.
 * A checkout we had already closed that Safepay now reports paid is money
 * with nowhere to go: it is raised to the admin rather than dropped.
 */
async function handleTrackerWebhook(tracker) {
  const t = await repo.findByCollectRef(tracker);
  if (!t) return null;
  if (t.collect_status === 'pending') {
    const r = await settlePending(t, { notifyFailure: true });
    return { transfer: t.ref, status: r.status };
  }
  if (t.collect_status === 'failed' && !t.issue) {
    const r = await safepay.inquire(tracker, paisa(t.amount_pkr));
    if (r.status === 'paid') {
      await transaction(async (client) => {
        await repo.update(client, t.id, { issue: 'late_payment', issueOpenedAt: { now: true } });
        await repo.addEvent(client, t.id, { actor: 'safepay', event: 'late_payment',
          message: 'Safepay reports this replaced checkout as paid — refund the landowner or pay it out by hand' });
      });
      return { transfer: t.ref, status: 'late_payment' };
    }
  }
  return { transfer: t.ref, already: t.collect_status };
}

// ---------------------------------------------------------------------------
// The job
// ---------------------------------------------------------------------------

/** Settle checkouts nobody came back from, then move every due payout on. */
async function runPayouts({ ownerIds = null } = {}) {
  const out = { checkouts: 0, collected: 0, failed: 0, payouts: 0, sent: 0, retried: 0, issues: 0 };
  if (safepay.isConfigured()) {
    for (const t of await repo.stalePendingCollections(STALE_AFTER_SECONDS, ownerIds)) {
      out.checkouts += 1;
      const r = await settlePending(t, { notifyFailure: true });
      if (r.status === 'paid') out.collected += 1;
      if (r.status === 'failed') out.failed += 1;
    }
  }
  for (const id of await repo.duePayouts(ownerIds)) {
    out.payouts += 1;
    const outcome = await advanceSafely(id);
    if (outcome === 'sent') out.sent += 1;
    if (outcome === 'retry') out.retried += 1;
    if (outcome === 'failed' || outcome === 'no_account') out.issues += 1;
  }
  return out;
}

module.exports = {
  MAX_ATTEMPTS, ISSUE_LABELS, inAppEnabled, present, view, payExtras,
  reimbursementsOwed, markReimbursedOffline, closeOpenCheckouts,
  startCheckout, settlePending, refresh, getOne, cancel, confirmReceived, reportNotReceived,
  checkoutReturn, handleTrackerWebhook, onAccountSaved, advance, advanceSafely, runPayouts,
};
