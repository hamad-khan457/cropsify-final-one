/**
 * Paying workers through Cropsify — the money side of a wage request.
 *
 *   1. Collection. The landowner taps "Approve & pay". The Cropsify part of the
 *      request (every line not paid in cash) becomes ONE Safepay checkout. Only
 *      Safepay's answer, asked by the server, makes it paid — when the browser
 *      comes back, when the app asks, from the webhook, or from the job. Paid,
 *      the request is approved: Cropsify lines are queued for payout and cash
 *      lines become due from the manager. A cash-only request is approved
 *      without a checkout.
 *   2. Payout. Each worker's line is paid out on its own through the shared
 *      payout step (payouts/payout.leg.js): one try, a 30-minute wait, a check
 *      with the rail, one retry, then the admin. A worker account flagged as
 *      shared with another user is held for the admin before any money moves.
 *   3. The worker confirms "received" — or says it never came, which raises an
 *      issue for the admin (wages.admin.service).
 *
 * Every step writes to wage_events. A line is locked while the engine moves
 * it, so a payout is never sent twice when the job and a request meet.
 */
const crypto = require('crypto');
const repo = require('./wages.repository');
const { presentRequest } = require('./wages.present');
const leg = require('../payouts/payout.leg');
const provider = require('../payouts/payout.provider');
const accounts = require('../payouts/payout.accounts.service');
// The module, not destructured, so the tests can stand in for Safepay.
const safepay = require('../billing/safepay.provider');
const notifications = require('../notifications/notification.service');
const { transaction } = require('../../config/database');

const UNKNOWN_GIVE_UP_MS = 10 * 60 * 1000;
const PENDING_GIVE_UP_MS = 24 * 60 * 60 * 1000;
const STALE_AFTER_SECONDS = 60;

const pkr = (n) => `Rs ${Number(n).toLocaleString('en-US', { maximumFractionDigits: 2 })}`;
const paisa = (n) => Math.round(Number(n) * 100);

function httpError(statusCode, message, extra = {}) {
  return Object.assign(new Error(message), { statusCode, ...extra });
}
const notFound = () => httpError(404, 'Wage request not found');

/** yyyyMMddHHmmss in Pakistan time (UTC+5, no daylight saving). */
function pktStamp(d) {
  const t = new Date(d.getTime() + 5 * 60 * 60 * 1000);
  const p = (n) => String(n).padStart(2, '0');
  return `${t.getUTCFullYear()}${p(t.getUTCMonth() + 1)}${p(t.getUTCDate())}`
    + `${p(t.getUTCHours())}${p(t.getUTCMinutes())}${p(t.getUTCSeconds())}`;
}

/** W + PKT timestamp + 5 random digits (20 characters): a request's ref, and each checkout's order id. */
function newRef(now = new Date()) {
  return `W${pktStamp(now)}${String(crypto.randomInt(0, 100000)).padStart(5, '0')}`;
}

function returnUrl(kind, ref) {
  const base = (process.env.PUBLIC_URL || 'http://localhost:5000').replace(/\/+$/, '');
  return `${base}/api/v1/payouts/safepay/${kind}/${encodeURIComponent(ref)}`;
}

function inAppEnabled() {
  return safepay.isConfigured() && provider.isConfigured();
}

/** "1–7 Dec" style, for messages. */
function periodWords(r) {
  const fmt = (d, opts) => new Date(`${d}T00:00:00Z`).toLocaleDateString('en-GB', { timeZone: 'UTC', ...opts });
  return r.period_start === r.period_end
    ? fmt(r.period_start, { day: 'numeric', month: 'short' })
    : `${fmt(r.period_start, { day: 'numeric', month: 'short' })} – ${fmt(r.period_end, { day: 'numeric', month: 'short' })}`;
}

/**
 * Tell a worker, in their language: Urdu unless they chose English (a
 * worker's app opens in Urdu — users.lang is only an explicit choice).
 */
async function notifyWorker(userId, type, { ur, en, entityId }) {
  if (!userId) return null;
  const person = await repo.personOf(userId);
  const text = person?.lang === 'en' ? en : ur;
  return notifications.notify(userId, type, { ...text, entityType: 'wage_line', entityId });
}

/** Who pays this request: its landowner, or — paying a worker directly — its manager. */
const payerOf = (r) => (r.paid_by === 'manager' ? r.manager_id : r.owner_id);
const payerRole = (r) => (r.paid_by === 'manager' ? 'manager' : 'landowner');

/**
 * After a "Pay & remove" is paid: take its worker off the parcel. Required
 * here, not at the top: the workers module requires the wages service.
 */
async function settleWorkers(r, lines) {
  if (!r.settles_worker) return;
  const workers = require('../workers/worker.service');
  for (const l of lines) await workers.endAfterSettlement(l.worker_id);
}

async function view(requestId, role) {
  const r = await repo.findRequestView(requestId);
  if (!r) return null;
  return presentRequest(r, { lines: await repo.listLines(requestId), role, inAppPayments: inAppEnabled() });
}

// ---------------------------------------------------------------------------
// Leg 1 — the landowner approves and pays Cropsify
// ---------------------------------------------------------------------------

/** Approve a cash-only request, or one whose payment just arrived: release its lines. */
async function approveLines(client, r, { actor, actorId = null }) {
  const released = await repo.releaseLines(client, r.id);
  const cropsify = released.filter((l) => l.pay_method === 'cropsify').length;
  const cash = released.length - cropsify;
  await repo.addEvent(client, r.id, null, {
    actor, actorId, event: 'approved',
    message: [cropsify && `${cropsify} worker${cropsify === 1 ? '' : 's'} queued for payout`,
      cash && `${cash} to be paid in cash by the manager`].filter(Boolean).join('; ') || 'Approved',
  });
  return released;
}

/** After a request is approved: tell the manager and each worker, then start the payouts. */
async function afterApproved(requestId) {
  const r = await repo.findRequestView(requestId);
  const lines = await repo.listLines(requestId);
  if (r.paid_by === 'manager') return afterPaidDirectly(r, lines);
  await notifications.notify(r.manager_id, 'wage_request', {
    title: `${r.owner_name} approved ${pkr(r.total_pkr)} of wages`,
    body: `${periodWords(r)} on ${r.parcel_name}. `
      + (Number(r.cash_pkr) > 0 ? `${pkr(r.cash_pkr)} is yours to pay in cash — mark each worker paid in the app.` : 'Cropsify is paying the workers now.'),
    entityType: 'wage_request', entityId: r.id,
  });
  if (Number(r.cropsify_pkr) > 0) {
    await notifications.notify(r.owner_id, 'wage_request', {
      title: `Paid ${pkr(r.cropsify_pkr)} — Cropsify is paying the workers`,
      body: 'You will be told when every worker has been paid.',
      entityType: 'wage_request', entityId: r.id,
    });
  }
  for (const l of lines) {
    const amount = pkr(l.amount_pkr);
    if (l.pay_method === 'cash') {
      await notifyWorker(l.worker_user_id, 'wage_incoming', {
        entityId: l.id,
        ur: { title: `آپ کی اجرت ${amount} منظور ہو گئی`, body: 'مینیجر یہ رقم نقد دے گا۔ پیسے ملنے پر ایپ میں "مل گیا" دبائیں۔' },
        en: { title: `Your wages of ${amount} were approved`, body: 'Your manager will pay you in cash. Tap “Received” in the app when you get it.' },
      });
    } else {
      await notifyWorker(l.worker_user_id, 'wage_incoming', {
        entityId: l.id,
        ur: { title: `آپ کی اجرت ${amount} آ رہی ہے`, body: 'مالک نے ادائیگی کر دی۔ کراپسیفائی یہ رقم آپ کے اکاؤنٹ میں بھیج رہا ہے۔' },
        en: { title: `Your wages of ${amount} are on the way`, body: 'The landowner has paid. Cropsify is sending it to your account.' },
      });
    }
  }
  for (const l of lines.filter((x) => x.pay_method === 'cropsify')) await advanceLineSafely(l.id);
}

/** A manager paid a worker directly: tell the worker and the landowner, start the payout, settle. */
async function afterPaidDirectly(r, lines) {
  const names = lines.map((l) => l.worker_name).join(', ');
  await notifications.notify(r.owner_id, 'wage_request', {
    title: `${r.manager_name} paid ${names} ${pkr(r.total_pkr)}`,
    body: `Wages for ${periodWords(r)} on ${r.parcel_name}`
      + (r.settles_worker ? ', and removed them from the parcel.' : '.') + ' Nothing for you to do.',
    entityType: 'wage_request', entityId: r.id,
  });
  for (const l of lines) {
    const amount = pkr(l.amount_pkr);
    await notifyWorker(l.worker_user_id, 'wage_incoming', l.pay_method === 'cash'
      ? { entityId: l.id,
        ur: { title: `مینیجر نے بتایا کہ آپ کو ${amount} نقد دیے گئے`, body: 'پیسے ملے ہیں تو "مل گیا" دبائیں، ورنہ "نہیں ملا"۔' },
        en: { title: `Your manager says you were paid ${amount} in cash`, body: 'Tap “Received” if you got it, or “Not received” if not.' } }
      : { entityId: l.id,
        ur: { title: `آپ کی اجرت ${amount} آ رہی ہے`, body: 'مینیجر نے ادائیگی کر دی۔ کراپسیفائی یہ رقم آپ کے اکاؤنٹ میں بھیج رہا ہے۔' },
        en: { title: `Your wages of ${amount} are on the way`, body: 'Your manager has paid. Cropsify is sending it to your account.' } });
  }
  await settleWorkers(r, lines);
  for (const l of lines.filter((x) => x.pay_method === 'cropsify')) await advanceLineSafely(l.id);
  await tellIfCompleted(r.id);
}

/**
 * The payer's "Pay" — the landowner's "Approve & pay", or a manager paying a
 * worker directly. The Cropsify part opens a Safepay checkout
 * (a new one per try; a still-open one is asked about first); a request with
 * nothing to pay through Cropsify is approved on the spot.
 */
async function approveAndPay(payerId, requestId) {
  let r = await repo.findRequest(requestId);
  if (!r || payerOf(r) !== payerId) throw notFound();
  const actor = payerRole(r);
  if (r.status !== 'submitted') throw httpError(409, 'This wage request is no longer open');
  if (r.collect_status === 'pending') {
    const result = await settlePending(r);
    if (result.status === 'paid') return { request: await view(r.id, actor), checkoutUrl: null };
    if (result.status !== 'failed') {
      await onCollectFailed(r, { status: 'failed', code: 'SUPERSEDED', message: 'Replaced by a newer checkout' });
    }
    r = await repo.findRequest(requestId);
  }

  if (Number(r.cropsify_pkr) === 0) {
    const approved = await transaction(async (client) => {
      const row = await repo.findRequest(requestId, client, { lock: true });
      if (row.status !== 'submitted') return false;
      await repo.updateRequest(client, row.id, { status: 'approved', decidedAt: { now: true } });
      await approveLines(client, row, { actor, actorId: payerId });
      return true;
    });
    if (!approved) throw httpError(409, 'This wage request is no longer open');
    await afterApproved(requestId);
    return { request: await view(requestId, actor), checkoutUrl: null };
  }

  if (!inAppEnabled()) {
    throw Object.assign(httpError(503, 'Paying through Cropsify is not set up on this server yet'), { expose: true });
  }

  const opened = await transaction(async (client) => {
    const row = await repo.findRequest(requestId, client, { lock: true });
    if (row.status !== 'submitted' || row.collect_status === 'pending') {
      throw httpError(409, 'This wage request is no longer waiting for payment');
    }
    const ref = newRef();
    const updated = await repo.updateRequest(client, row.id, {
      checkoutRef: ref, collectStatus: 'pending', collectRef: null, collectCode: null, collectMessage: null,
      checkoutOpenedAt: { now: true },
    }, { pushTracker: row.collect_ref || null });
    await repo.addEvent(client, row.id, null, {
      actor, actorId: payerId, event: 'checkout_opened',
      message: `Started paying ${pkr(row.cropsify_pkr)} through Safepay`
        + (Number(row.cash_pkr) > 0 ? ` (${pkr(row.cash_pkr)} more is paid in cash by the manager)` : ''),
      detail: { checkoutRef: ref },
    });
    return updated;
  });

  let checkout;
  try {
    checkout = await safepay.createCheckout({
      txnRefNo: opened.checkout_ref,
      amountPkr: Number(opened.cropsify_pkr),
      redirectUrl: returnUrl('return', opened.checkout_ref),
      cancelUrl: returnUrl('cancel', opened.checkout_ref),
    });
  } catch (err) {
    console.error('[wages] Safepay checkout could not be opened', { ref: opened.checkout_ref, message: err.message });
    await onCollectFailed(opened, { status: 'failed', code: null, message: 'Could not open the Safepay checkout' });
    throw Object.assign(httpError(502, 'Safepay is not answering right now — please try again in a minute'), { expose: true });
  }
  await transaction(async (client) => {
    await repo.updateRequest(client, opened.id, { collectRef: checkout.tracker });
    await repo.addEvent(client, opened.id, null, {
      actor: 'safepay', event: 'checkout_ready', message: 'Safepay checkout opened', detail: { tracker: checkout.tracker },
    });
  });
  return { request: await view(requestId, actor), checkoutUrl: checkout.checkoutUrl };
}

/** Ask Safepay how the open checkout went, and settle it. */
async function settlePending(r, { notifyFailure = false } = {}) {
  let result = r.collect_ref && safepay.isConfigured()
    ? await safepay.inquire(r.collect_ref, paisa(r.cropsify_pkr))
    : { status: 'unknown', code: 'NOT_FOUND', message: 'The payment never reached Safepay' };
  const age = Date.now() - new Date(r.checkout_opened_at || r.created_at).getTime();
  if (result.status === 'unknown' && result.code && age > UNKNOWN_GIVE_UP_MS) {
    result = { ...result, status: 'failed', message: 'Safepay has no record of this payment' };
  } else if (result.status !== 'paid' && result.status !== 'failed' && age > PENDING_GIVE_UP_MS) {
    result = { ...result, status: 'failed', message: 'The checkout was not completed in time' };
  }
  if (result.status === 'paid') await onCollected(r, result);
  else if (result.status === 'failed') await onCollectFailed(r, result, { notifyFailure });
  else if (result.status === 'pending') await repo.noteCollection(r.id, result);
  return result;
}

async function onCollectFailed(r, result, { notifyFailure = false } = {}) {
  const changed = await transaction(async (client) => {
    const row = await repo.settleCollection(client, r.id, r.checkout_ref, result);
    if (!row) return null;
    await repo.addEvent(client, r.id, null, {
      actor: ['SUPERSEDED', 'CANCELLED'].includes(result.code) ? payerRole(r) : 'safepay',
      event: 'payment_failed', message: result.message || 'The payment did not go through', detail: { code: result.code || null },
    });
    return row;
  });
  if (changed && notifyFailure) {
    await notifications.notify(payerOf(changed), 'wage_request', {
      title: `Your payment of ${pkr(changed.cropsify_pkr)} for wages did not go through`,
      body: `${result.message ? `${result.message}. ` : ''}Nothing was charged — you can pay again from the wage request.`,
      entityType: 'wage_request', entityId: changed.id,
    });
  }
  return changed;
}

/** Safepay confirmed the landowner paid: approve the request and start each payout. */
async function onCollected(r, result) {
  const done = await transaction(async (client) => {
    const row = await repo.settleCollection(client, r.id, r.checkout_ref, { status: 'paid', code: result.code, message: null });
    if (!row) return null;
    await repo.addEvent(client, row.id, null, {
      actor: 'safepay', event: 'payment_received',
      message: `Safepay confirmed the ${payerRole(row)} paid ${pkr(row.cropsify_pkr)}`, detail: { code: result.code },
    });
    await approveLines(client, row, { actor: 'system' });
    return row;
  });
  if (done) await afterApproved(done.id);
}

/**
 * Before a request is closed (rejected, withdrawn): ask Safepay about an open
 * checkout and close it if unpaid. Returns the request as it now stands.
 */
async function closeOpenCheckout(r, reason) {
  if (r.collect_status !== 'pending') return r;
  const result = await settlePending(r);
  if (result.status !== 'paid' && result.status !== 'failed') {
    await onCollectFailed(r, { status: 'failed', code: 'SUPERSEDED', message: reason });
  }
  return repo.findRequest(r.id);
}

// ---------------------------------------------------------------------------
// Leg 2 — Cropsify pays each worker
// ---------------------------------------------------------------------------

async function advanceLineSafely(id) {
  try {
    return await advanceLine(id);
  } catch (err) {
    console.error('[wages] could not move payout on', { id, message: err.message });
    return null;
  }
}

async function advanceLine(id) {
  const out = await transaction(async (client) => {
    const l = await repo.findLine(id, client, { lock: true });
    if (!l || l.pay_method !== 'cropsify') return { outcome: 'missing' };
    const r = await repo.findRequest(l.wage_request_id, client);
    const res = await leg.step(client, l, {
      recipientId: l.worker_user_id,
      who: 'worker',
      reference: (attempt) => `${r.ref}-${l.seq}-${attempt}`,
      amountPkr: Number(l.amount_pkr),
      update: (patch) => repo.updateLine(client, l.id, patch),
      addEvent: (ev) => repo.addEvent(client, r.id, l.id, ev),
      // An account another user also has, or another user's phone number, is
      // checked by a person before money goes to it — unless support released it.
      gate: async (account) => {
        if (l.flag_released_at) return null;
        const holding = accounts.holdingFlags(await accounts.accountFlags(account, client));
        return holding.length ? { issue: 'account_flagged', message: accounts.FLAG_LABELS[holding[0]] } : null;
      },
    });
    if (res.notify) res.l = await repo.findLineView(l.id, client);
    return res;
  });
  await tellLine(out);
  return out.outcome;
}

/** Notifications for what advanceLine did, after its transaction committed. */
async function tellLine(out) {
  if (!out.notify || !out.l) return;
  const l = out.l;
  const amount = pkr(l.amount_pkr);
  if (out.notify === 'sent') {
    const where = `${accounts.METHODS[l.account_method]} •••• ${l.account_last4}`;
    const whereUr = `${({ easypaisa: 'ایزی پیسہ', jazzcash: 'جاز کیش', raast: 'راست', bank: 'بینک اکاؤنٹ' })[l.account_method] || where} •••• ${l.account_last4}`;
    await notifyWorker(l.worker_user_id, 'wage_sent', {
      entityId: l.id,
      ur: { title: `${amount} آپ کے ${whereUr} میں بھیج دیے گئے`, body: 'پیسے ملنے پر ایپ میں "مل گیا" دبائیں۔ نہ ملیں تو "نہیں ملا" دبائیں۔' },
      en: { title: `${amount} sent to your ${where}`, body: 'Tap “Received” in the app once you see it, or “Not received” if it does not arrive.' },
    });
    await notifications.notify(l.manager_id, 'wage_sent', {
      title: `${l.worker_name} has been paid ${amount}`, body: `Delivered to their ${where}.`,
      entityType: 'wage_line', entityId: l.id,
    });
    await tellIfCompleted(l.wage_request_id);
  } else if (out.notify === 'no_account') {
    await notifyWorker(l.worker_user_id, 'wage_issue', {
      entityId: l.id,
      ur: { title: `${amount} وصول کرنے کے لیے اپنا اکاؤنٹ شامل کریں`, body: 'مالک نے ادائیگی کر دی ہے۔ ایپ میں "بٹوا" کھولیں اور ایزی پیسہ، جاز کیش یا بینک اکاؤنٹ شامل کریں۔' },
      en: { title: `Add your payout details to receive ${amount}`, body: 'The landowner has paid. Open Wallet in the app and add Easypaisa, JazzCash or a bank account.' },
    });
    await notifications.notify(l.manager_id, 'wage_issue', {
      title: `${l.worker_name} has no payout details`,
      body: `${amount} is waiting. Ask them to add Easypaisa, JazzCash or a bank account in their own app.`,
      entityType: 'wage_line', entityId: l.id,
    });
  } else if (out.notify === 'held') {
    await notifications.notify(l.owner_id, 'wage_issue', {
      title: `${l.worker_name}’s payout of ${amount} is held for a check`,
      body: `${out.reason}. Cropsify support will check it before sending — your money is safe.`,
      entityType: 'wage_line', entityId: l.id,
    });
  } else if (out.notify === 'failed') {
    await notifyWorker(l.worker_user_id, 'wage_issue', {
      entityId: l.id,
      ur: { title: `${amount} آپ کے اکاؤنٹ میں نہیں بھیجے جا سکے`, body: 'اپنے اکاؤنٹ کی تفصیل دیکھیں۔ کراپسیفائی سپورٹ کو اطلاع دے دی گئی ہے۔' },
      en: { title: `We could not send ${amount} to your account`, body: 'Check your payout details. Cropsify support has been told.' },
    });
    await notifications.notify(l.owner_id, 'wage_issue', {
      title: `The payout to ${l.worker_name} is delayed`,
      body: 'Your payment is safe with Cropsify. Our support team is resolving it — nothing for you to do.',
      entityType: 'wage_line', entityId: l.id,
    });
  }
}

/** When the last worker of a request is paid, the landowner and manager hear it once. */
async function tellIfCompleted(requestId) {
  const lines = await repo.listLines(requestId);
  if (!lines.length || !lines.every((l) => ['sent', 'manual', 'cash_paid'].includes(l.payout_status))) return;
  const marked = await transaction(async (client) => {
    const r = await repo.findRequest(requestId, client, { lock: true });
    if (await repo.hasEvent(client, requestId, 'completed')) return null;
    await repo.addEvent(client, requestId, null, { actor: 'system', event: 'completed', message: 'Every worker has been paid' });
    return r;
  });
  if (!marked) return;
  const r = await repo.findRequestView(requestId);
  const body = `${r.line_count} worker${r.line_count === 1 ? '' : 's'}, ${periodWords(r)} on ${r.parcel_name}.`;
  await notifications.notify(r.owner_id, 'wage_request', {
    title: `Every worker has been paid — ${pkr(r.total_pkr)}`, body, entityType: 'wage_request', entityId: r.id,
  });
  await notifications.notify(r.manager_id, 'wage_request', {
    title: `Every worker has been paid — ${pkr(r.total_pkr)}`, body, entityType: 'wage_request', entityId: r.id,
  });
}

/** A worker saved (confirmed) an account: wake their payouts that were waiting. */
async function onAccountSaved(userId) {
  const ids = await transaction(async (client) => {
    const rows = await repo.linesWaitingForAccount(userId, client);
    for (const l of rows) {
      const openIssue = l.issue && !l.issue_resolved_at;
      await repo.updateLine(client, l.id, {
        payoutStatus: 'queued', nextAttemptAt: { now: true }, flagReleasedAt: null,
        ...(l.payout_status === 'failed' ? { payoutAttempts: 0 } : {}),
        ...(openIssue ? { issueResolvedAt: { now: true }, resolution: 'auto_retried',
          resolutionNote: 'The worker updated their payout details' } : {}),
      });
      await repo.addEvent(client, l.wage_request_id, l.id, {
        actor: 'worker', actorId: userId, event: 'account_updated',
        message: 'The worker confirmed payout details — payout queued again',
      });
    }
    return rows.map((r) => r.id);
  });
  for (const id of ids) await advanceLineSafely(id);
  return ids.length;
}

// ---------------------------------------------------------------------------
// The app asking again, the landowner backing out
// ---------------------------------------------------------------------------

async function loadParty(userId, requestId) {
  const r = await repo.findRequest(requestId);
  if (!r || (r.owner_id !== userId && r.manager_id !== userId)) throw notFound();
  return r;
}

/** Safepay for an open checkout, the rail for every payout in flight. */
async function refresh(userId, requestId) {
  const r = await loadParty(userId, requestId);
  if (r.collect_status === 'pending' && safepay.isConfigured()) await settlePending(r);
  for (const l of await repo.listLines(requestId)) {
    if (['queued', 'on_hold', 'processing'].includes(l.payout_status)) await advanceLineSafely(l.id);
  }
  return view(requestId, r.owner_id === userId ? 'landowner' : 'manager');
}

async function cancelCheckout(payerId, requestId) {
  const r = await repo.findRequest(requestId);
  if (!r || payerOf(r) !== payerId) throw notFound();
  if (r.collect_status !== 'pending') throw httpError(409, 'There is no payment open on this request');
  const result = await settlePending(r);
  if (result.status !== 'paid' && result.status !== 'failed') {
    await onCollectFailed(r, { status: 'failed', code: 'CANCELLED', message: 'You cancelled the payment' });
  }
  return view(requestId, payerRole(r));
}

// ---------------------------------------------------------------------------
// Safepay's side: the browser coming back, and webhooks
// ---------------------------------------------------------------------------

async function checkoutReturn(ref, { tracker, cancelled = false } = {}) {
  const r = await repo.findRequestByCheckoutRef(ref);
  if (!r) return { status: 'unknown' };
  if (tracker && r.collect_ref && tracker !== r.collect_ref) return { status: 'unknown' };
  if (r.collect_status === 'pending' && safepay.isConfigured()) {
    const result = await settlePending(r);
    if (cancelled && result.status !== 'paid') {
      await onCollectFailed(r, { status: 'failed', code: 'CANCELLED', message: 'You cancelled the payment' });
    }
  }
  const v = await repo.findRequestView(r.id);
  return { status: v.collect_status || 'unknown', amountPkr: Number(v.cropsify_pkr), workerCount: v.line_count };
}

/**
 * The billing webhook's hand-off for a tracker that is neither a Pro payment
 * nor a manager payment. A replaced checkout that Safepay now reports paid is
 * money with nowhere to go: raised to the admin, never dropped.
 */
async function handleTrackerWebhook(tracker) {
  const r = await repo.findRequestByTracker(tracker);
  if (!r) return null;
  if (r.collect_ref === tracker && r.collect_status === 'pending') {
    const result = await settlePending(r, { notifyFailure: true });
    return { wageRequest: r.ref, status: result.status };
  }
  const replaced = r.collect_ref !== tracker || r.collect_status === 'failed';
  if (replaced && !(r.issue && !r.issue_resolved_at)) {
    const result = await safepay.inquire(tracker, paisa(r.cropsify_pkr));
    if (result.status === 'paid') {
      await transaction(async (client) => {
        await repo.updateRequest(client, r.id, { issue: 'late_payment', issueOpenedAt: { now: true }, issueResolvedAt: null });
        await repo.addEvent(client, r.id, null, { actor: 'safepay', event: 'late_payment',
          message: 'Safepay reports a replaced checkout as paid — refund the landowner or pay it out by hand',
          detail: { tracker } });
      });
      return { wageRequest: r.ref, status: 'late_payment' };
    }
  }
  return { wageRequest: r.ref, already: r.collect_status };
}

// ---------------------------------------------------------------------------
// The job
// ---------------------------------------------------------------------------

async function runWagePayouts({ ownerIds = null } = {}) {
  const out = { checkouts: 0, collected: 0, failed: 0, payouts: 0, sent: 0, retried: 0, issues: 0 };
  if (safepay.isConfigured()) {
    for (const r of await repo.stalePendingCollections(STALE_AFTER_SECONDS, ownerIds)) {
      out.checkouts += 1;
      const result = await settlePending(r, { notifyFailure: true });
      if (result.status === 'paid') out.collected += 1;
      if (result.status === 'failed') out.failed += 1;
    }
  }
  for (const id of await repo.dueLines(ownerIds)) {
    out.payouts += 1;
    const outcome = await advanceLineSafely(id);
    if (outcome === 'sent') out.sent += 1;
    if (outcome === 'retry') out.retried += 1;
    if (['failed', 'no_account', 'held'].includes(outcome)) out.issues += 1;
  }
  return out;
}

module.exports = {
  newRef, inAppEnabled, view, notifyWorker, periodWords, payerOf, afterApproved,
  approveAndPay, settlePending, closeOpenCheckout, refresh, cancelCheckout,
  advanceLine, advanceLineSafely, tellIfCompleted, onAccountSaved,
  checkoutReturn, handleTrackerWebhook, runWagePayouts,
};
