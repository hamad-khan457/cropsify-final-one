/**
 * Billing & plan: Free or Pro for each landowner, Pro paid one prepaid month at
 * a time through Safepay's hosted checkout.
 *
 * The rule that matters: the plan is never taken from the app. The server makes
 * the reference, takes the amount from plans.js, and opens the checkout; the app
 * only opens the link. Whether a payment went through is asked of Safepay by the
 * server — when the browser comes back, when the app asks, when a webhook
 * arrives, and from the hourly job — and only Safepay's answer makes anyone Pro.
 * Limits are counted here, on the server, at the moment something new is added
 * — existing parcels and managers are never taken away when a plan lapses.
 */
const crypto = require('crypto');
const repo = require('./billing.repository');
const { PLANS, PRO_PERIOD_DAYS, effectivePlan } = require('./plans');
// The module, not destructured, so the tests can stand in for Safepay.
const safepay = require('./safepay.provider');
const notifications = require('../notifications/notification.service');

function httpError(statusCode, message, details) {
  return Object.assign(new Error(message), { statusCode, ...(details ? { details } : {}) });
}

function notConfigured() {
  return Object.assign(httpError(503, 'Payments are not set up on this server yet'), { expose: true });
}

const LIMIT_WORDS = {
  parcels: (max) => `The Free plan allows ${max} parcel${max === 1 ? '' : 's'} — upgrade to Pro to add more`,
  managers: (max) => `The Free plan allows ${max} manager${max === 1 ? '' : 's'} — upgrade to Pro to add more`,
  satellite: () => 'Satellite monitoring is part of Cropsify Pro',
};

// A payment Safepay has no record of after this long never reached it.
const UNKNOWN_GIVE_UP_MS = 10 * 60 * 1000;
// A checkout nobody finished within a day is closed as failed.
const PENDING_GIVE_UP_MS = 24 * 60 * 60 * 1000;
// The job asks Safepay about a pending payment once it is this old.
const STALE_AFTER_SECONDS = 120;
// Remind this many days before paid Pro ends.
const REMIND_DAYS = 3;

/** "13 Nov 2026" in Pakistan time, for notification text. */
function dateWords(d) {
  return new Date(d).toLocaleDateString('en-GB', {
    day: 'numeric', month: 'short', year: 'numeric', timeZone: 'Asia/Karachi',
  });
}

async function planOf(ownerId) {
  return effectivePlan(await repo.find(ownerId));
}

/**
 * Throws 402 PLAN_LIMIT when adding one more `kind` would go past the owner's
 * plan. `managerId`: a manager already on one of the owner's parcels is not a
 * new manager, so assigning them to another parcel is always allowed.
 */
async function assertWithinLimit(ownerId, kind, { managerId } = {}) {
  const plan = await planOf(ownerId);
  const limits = PLANS[plan].limits;

  if (kind === 'satellite') {
    if (!limits.satellite) {
      throw httpError(402, LIMIT_WORDS.satellite(), { code: 'PLAN_LIMIT', limit: 'satellite', plan });
    }
    return;
  }

  const max = limits[kind];
  if (max == null) return;
  if (kind === 'managers' && managerId && await repo.managesForOwner(ownerId, managerId)) return;

  const used = (await repo.usage(ownerId))[kind];
  if (used >= max) {
    throw httpError(402, LIMIT_WORDS[kind](max), { code: 'PLAN_LIMIT', limit: kind, plan, max });
  }
}

/** Paid through Safepay and still running. */
function paidAndRunning(row, now = new Date()) {
  return Boolean(!row?.granted_by_admin && row?.paid_until && new Date(row.paid_until) > now);
}

/**
 * Paying is allowed only when no paid month is running: Pro is bought again
 * once the current month has ended, never on top of it. Admin-given Pro has
 * nothing to pay for.
 */
function canPay(row, now = new Date()) {
  if (row?.granted_by_admin) return false;
  return !paidAndRunning(row, now);
}

/** yyyyMMddHHmmss in Pakistan time (UTC+5, no daylight saving). */
function pktStamp(d) {
  const t = new Date(d.getTime() + 5 * 60 * 60 * 1000);
  const p = (n) => String(n).padStart(2, '0');
  return `${t.getUTCFullYear()}${p(t.getUTCMonth() + 1)}${p(t.getUTCDate())}`
    + `${p(t.getUTCHours())}${p(t.getUTCMinutes())}${p(t.getUTCSeconds())}`;
}

/** Our order id: T + PKT timestamp + 5 random digits (20 characters). */
function newTxnRefNo(now = new Date()) {
  return `T${pktStamp(now)}${String(crypto.randomInt(0, 100000)).padStart(5, '0')}`;
}

/** The billing screen. */
async function getBilling(userId) {
  const [row, usage, pending] = await Promise.all([
    repo.find(userId), repo.usage(userId), repo.latestPending(userId),
  ]);
  return present(row, usage, pending);
}

function present(row, usage, pending = null) {
  const plan = effectivePlan(row);
  const paid = paidAndRunning(row);
  return {
    plan,
    planName: PLANS[plan].name,
    // Where Pro comes from, so the app can say "paid until" or "given by the team".
    source: row?.granted_by_admin ? 'admin' : paid ? 'paid' : plan === 'pro' ? 'default' : null,
    paidUntil: paid ? row.paid_until : null,
    pendingPayment: pending
      ? { txnRefNo: pending.txn_ref_no, amountPkr: pending.amount_pkr, createdAt: pending.created_at }
      : null,
    // Whether the Upgrade / Renew button can open a checkout right now.
    canPay: safepay.isConfigured() && canPay(row),
    limits: PLANS[plan].limits,
    usage,
    pro: { name: PLANS.pro.name, pricePkr: PLANS.pro.pricePkr, interval: PLANS.pro.interval,
           periodDays: PRO_PERIOD_DAYS, limits: PLANS.pro.limits },
    free: { name: PLANS.free.name, limits: PLANS.free.limits },
    paymentsEnabled: safepay.isConfigured(),
  };
}

function paymentView(payment, result) {
  return {
    txnRefNo: payment.txn_ref_no,
    amountPkr: payment.amount_pkr,
    status: result.status === 'unknown' ? 'pending' : result.status,
    message: result.message || null,
  };
}

/**
 * Record Safepay's answer and, when it made this landowner Pro, say so.
 * `notifyFailure`: a payment found failed later (by the job) is told by
 * notification; one that fails while the landowner is looking is shown there.
 */
async function settle(payment, result, { notifyFailure = false } = {}) {
  const before = await repo.find(payment.user_id);
  const after = await repo.settlePayment(payment.txn_ref_no, result, PRO_PERIOD_DAYS);
  if (after) {
    await announce(payment.user_id, before, after);
  } else if (result.status === 'failed' && notifyFailure) {
    await notifications.notify(payment.user_id, 'billing_payment_failed', {
      title: 'Your payment for Pro did not go through',
      body: result.message
        ? `${result.message}. Nothing was charged — you can try again in Billing & plan.`
        : 'Nothing was charged — you can try again in Billing & plan.',
      entityType: 'billing',
    });
  }
}

/**
 * Ask Safepay how a pending payment went, and settle it. A payment Safepay has
 * no record of, or a checkout nobody finished within a day, is closed as failed.
 */
async function settlePending(payment, opts) {
  let result = payment.provider_ref
    ? await safepay.inquire(payment.provider_ref, payment.amount_pkr * 100)
    : { status: 'unknown', code: 'NOT_FOUND', message: 'The payment never reached Safepay' };
  const age = Date.now() - new Date(payment.created_at).getTime();
  if (result.status === 'unknown' && result.code && age > UNKNOWN_GIVE_UP_MS) {
    result = { ...result, status: 'failed', message: 'Safepay has no record of this payment' };
  } else if (result.status !== 'paid' && result.status !== 'failed' && age > PENDING_GIVE_UP_MS) {
    result = { ...result, status: 'failed', message: 'The checkout was not completed in time' };
  }
  if (result.status !== 'unknown') await settle(payment, result, opts);
  return result;
}

/** Where Safepay sends the browser back to — this API, as the phone reaches it. */
function returnUrl(kind, txnRefNo) {
  const base = (process.env.PUBLIC_URL || 'http://localhost:5000').replace(/\/+$/, '');
  return `${base}/api/v1/billing/safepay/${kind}/${encodeURIComponent(txnRefNo)}`;
}

/**
 * Every payment of this landowner still waiting for Safepay's answer, asked
 * about now. Returns each with its result, oldest first.
 */
async function settleOpen(userId, opts) {
  const open = await repo.stalePending(0, [userId]);
  const out = [];
  for (const p of open) out.push({ payment: p, result: await settlePending(p, opts) });
  return out;
}

/**
 * Open a Safepay checkout for one prepaid period of Pro. The app opens the
 * returned link in the browser; nothing about the outcome is taken from it.
 * An earlier checkout left unfinished does not block a new one, but Safepay is
 * asked about it first: if it went through, this landowner is already Pro and
 * is not charged a second time.
 */
async function startCheckout(userId) {
  if (!safepay.isConfigured()) throw notConfigured();
  await settleOpen(userId);
  const row = await repo.find(userId);
  if (row?.granted_by_admin) {
    throw httpError(409, 'Your Pro plan is given by the Cropsify team — there is nothing to pay');
  }
  if (!canPay(row)) {
    throw httpError(409, `Pro is already active until ${dateWords(row.paid_until)}. `
      + 'You can pay for the next month once it ends.');
  }

  const payment = await repo.createPayment({
    userId,
    txnRefNo: newTxnRefNo(),
    amountPkr: PLANS.pro.pricePkr,
  });
  let checkout;
  try {
    checkout = await safepay.createCheckout({
      txnRefNo: payment.txn_ref_no,
      amountPkr: payment.amount_pkr,
      redirectUrl: returnUrl('return', payment.txn_ref_no),
      cancelUrl: returnUrl('cancel', payment.txn_ref_no),
    });
  } catch (err) {
    console.error('[billing] Safepay checkout could not be opened', { userId, message: err.message });
    await repo.settlePayment(payment.txn_ref_no,
      { status: 'failed', code: null, message: 'Could not open the Safepay checkout' }, PRO_PERIOD_DAYS);
    throw Object.assign(httpError(502, 'Safepay is not answering right now — please try again in a minute'),
      { expose: true });
  }
  await repo.setProviderRef(payment.txn_ref_no, checkout.tracker);
  return {
    txnRefNo: payment.txn_ref_no,
    amountPkr: payment.amount_pkr,
    checkoutUrl: checkout.checkoutUrl,
    billing: await getBilling(userId),
  };
}

/**
 * Safepay sent the browser back. The visit itself proves nothing — anyone can
 * open this URL — so Safepay is asked about the tracker we stored, and a
 * tracker in the URL that is not ours is ignored. Returns what the page shows.
 */
async function checkoutReturn(txnRefNo, { tracker, cancelled = false } = {}) {
  const payment = await repo.findPayment(txnRefNo);
  if (!payment) return { status: 'unknown' };
  if (tracker && payment.provider_ref && tracker !== payment.provider_ref) return { status: 'unknown' };

  if (payment.status === 'pending' && safepay.isConfigured()) {
    const result = await settlePending(payment);
    if (cancelled && result.status !== 'paid') {
      // Safepay was asked first: a cancel page after a payment that went
      // through is still paid.
      await settle(payment, { status: 'failed', code: 'CANCELLED', message: 'You cancelled the payment' });
      return { status: 'failed' };
    }
  }
  const [after, sub] = await Promise.all([repo.findPayment(txnRefNo), repo.find(payment.user_id)]);
  return { status: after.status, paidUntil: after.status === 'paid' ? sub?.paid_until || null : null };
}

/**
 * A webhook from Safepay. Its signature must hold, and even then the payload
 * is only a prompt: the tracker is looked up and Safepay asked, as everywhere.
 */
async function handleWebhook(rawBody, body, signature) {
  if (!safepay.verifyWebhook(rawBody, body, signature)) {
    throw httpError(400, 'Invalid Safepay signature');
  }
  const data = body?.data || {};
  const tracker = data.tracker?.token || data.tracker || data.token || null;
  const payment = typeof tracker === 'string' ? await repo.findByProviderRef(tracker) : null;
  if (!payment) {
    // Safepay has one webhook endpoint per merchant: a tracker that is not a
    // Pro payment may be a landowner paying a manager (payouts module) or
    // paying workers' wages (wages module).
    const transfer = typeof tracker === 'string'
      ? (await require('../payouts/transfers.service').handleTrackerWebhook(tracker))
        ?? (await require('../wages/wages.payouts.service').handleTrackerWebhook(tracker))
      : null;
    return transfer ? { handled: body?.type || 'unknown', ...transfer } : { ignored: body?.type || 'unknown' };
  }
  if (payment.status !== 'pending') return { already: payment.status };
  const result = await settlePending(payment, { notifyFailure: true });
  return { handled: body?.type || 'unknown', status: result.status };
}

/**
 * The app asks again while a payment is pending: the server asks Safepay about
 * every open checkout — the one that was paid need not be the newest. The one
 * reported is the paid one if any, otherwise the newest.
 * With nothing pending it is just the billing screen.
 */
async function refresh(userId) {
  if (!(await repo.latestPending(userId))) return { payment: null, billing: await getBilling(userId) };
  if (!safepay.isConfigured()) throw notConfigured();
  const settled = await settleOpen(userId);
  const shown = settled.find((s) => s.result.status === 'paid') || settled[settled.length - 1];
  return {
    payment: shown ? paymentView(shown.payment, shown.result) : null,
    billing: await getBilling(userId),
  };
}

/** Tell the landowner Pro has started, or been extended — once per change. */
async function announce(userId, before, after) {
  const wasPro = effectivePlan(before) === 'pro';
  const isPro = effectivePlan(after) === 'pro';
  if (!wasPro && isPro) {
    await notifications.notify(userId, 'billing_activated', {
      title: 'Welcome to Cropsify Pro',
      body: paidAndRunning(after)
        ? `Up to ${PLANS.pro.limits.parcels} parcels, paid until ${dateWords(after.paid_until)}.`
        : `Up to ${PLANS.pro.limits.parcels} parcels.`,
      entityType: 'billing',
    });
  } else if (wasPro && paidAndRunning(after)
      && (!before?.paid_until || new Date(after.paid_until) > new Date(before.paid_until))) {
    await notifications.notify(userId, 'billing_activated', {
      title: 'Cropsify Pro renewed',
      body: `Paid until ${dateWords(after.paid_until)}. Thank you.`,
      entityType: 'billing',
    });
  }
}

// ── For the billing_renewals job ─────────────────────────────────────────────
// `userIds` narrows each to these landowners (tests share the dev database).

/** Payments nobody has heard back about: ask Safepay. */
async function settleStale({ userIds = null } = {}) {
  if (!safepay.isConfigured()) return { checked: 0, paid: 0, failed: 0, skipped: 'not configured' };
  const stale = await repo.stalePending(STALE_AFTER_SECONDS, userIds);
  const out = { checked: stale.length, paid: 0, failed: 0 };
  for (const p of stale) {
    const r = await settlePending(p, { notifyFailure: true });
    if (r.status === 'paid') out.paid += 1;
    if (r.status === 'failed') out.failed += 1;
  }
  return out;
}

/** Nothing renews by itself, so say so a few days ahead — once per paid period. */
async function remindExpiring({ userIds = null } = {}) {
  const due = await repo.claimExpiring(REMIND_DAYS, userIds);
  for (const s of due) {
    await notifications.notify(s.user_id, 'billing_expiring', {
      title: `Cropsify Pro ends on ${dateWords(s.paid_until)}`,
      body: 'Pro does not renew by itself. Once it ends you can pay for the next month '
        + `in Billing & plan to keep room for ${PLANS.pro.limits.parcels} parcels.`,
      entityType: 'billing',
    });
  }
  return { reminded: due.length };
}

async function notifyExpired({ userIds = null } = {}) {
  const ended = await repo.claimExpired(userIds);
  for (const s of ended) {
    await notifications.notify(s.user_id, 'billing_expired', {
      title: 'Cropsify Pro has ended',
      body: `Your parcels and managers stay. Free allows ${PLANS.free.limits.parcels} parcels — `
        + 'renew any time in Billing & plan.',
      entityType: 'billing',
    });
  }
  return { ended: ended.length };
}

/** The admin panel's fallback: Pro without payment, or taken away again. */
async function grant(userId, granted) {
  const user = await repo.findUser(userId);
  if (!user) throw httpError(404, 'User not found');
  if (user.role !== 'landowner') throw httpError(422, 'Only landowners have a plan');
  const before = await repo.find(userId);
  const after = await repo.setGrant(userId, granted);
  await announce(userId, before, after);
  return present(after, await repo.usage(userId), await repo.latestPending(userId));
}

module.exports = {
  planOf,
  assertWithinLimit,
  getBilling,
  startCheckout,
  checkoutReturn,
  handleWebhook,
  refresh,
  settleStale,
  remindExpiring,
  notifyExpired,
  grant,
};
