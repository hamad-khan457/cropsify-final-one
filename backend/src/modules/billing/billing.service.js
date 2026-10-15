/**
 * Billing & plan: Free or Pro for each landowner, Pro paid through JazzCash one
 * prepaid month at a time.
 *
 * The rule that matters: the plan is never taken from the app. The app sends a
 * JazzCash number and the last six CNIC digits; the server makes the reference,
 * takes the amount from plans.js, asks JazzCash, and only JazzCash's signed
 * answer — at the time, or later through an inquiry — makes anyone Pro. Limits
 * are counted here, on the server, at the moment something new is added —
 * existing parcels and managers are never taken away when a plan lapses.
 */
const crypto = require('crypto');
const repo = require('./billing.repository');
const { PLANS, PRO_PERIOD_DAYS, effectivePlan } = require('./plans');
// The module, not destructured, so the tests can stand in for JazzCash.
const provider = require('./jazzcash.provider');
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

// A payment JazzCash has no record of after this long never reached it.
const UNKNOWN_GIVE_UP_MS = 10 * 60 * 1000;
// A payment nobody approved after this long has expired on JazzCash's side.
const PENDING_GIVE_UP_MS = 24 * 60 * 60 * 1000;
// A new payment is refused while an earlier one may still be approved, so a
// landowner tapping Pay twice is not charged twice.
const PENDING_BLOCK_MS = 3 * 60 * 1000;
// The job asks JazzCash about a pending payment once it is this old.
const STALE_AFTER_SECONDS = 120;
// Remind this many days before paid Pro ends.
const REMIND_DAYS = 3;
const DAY_MS = 24 * 60 * 60 * 1000;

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

/** Paid through JazzCash and still running. */
function paidAndRunning(row, now = new Date()) {
  return Boolean(!row?.granted_by_admin && row?.paid_until && new Date(row.paid_until) > now);
}

/**
 * Paying is allowed until one full period is already paid ahead — a second tap
 * a minute after paying does not quietly buy a second month. Admin-given Pro
 * has nothing to pay for.
 */
function canPay(row, now = new Date()) {
  if (row?.granted_by_admin) return false;
  if (!row?.paid_until) return true;
  return new Date(row.paid_until) - now < PRO_PERIOD_DAYS * DAY_MS;
}

/** T + PKT timestamp + 5 random digits: 20 characters, JazzCash's maximum. */
function newTxnRefNo(now = new Date()) {
  return `T${provider.pktStamp(now)}${String(crypto.randomInt(0, 100000)).padStart(5, '0')}`;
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
    source: row?.granted_by_admin ? 'admin' : paid ? 'jazzcash' : plan === 'pro' ? 'default' : null,
    paidUntil: paid ? row.paid_until : null,
    wallet: paid ? row.wallet_label : null,
    pendingPayment: pending
      ? { txnRefNo: pending.txn_ref_no, amountPkr: pending.amount_pkr, createdAt: pending.created_at }
      : null,
    // Whether the Upgrade / Renew button can take a payment right now.
    canPay: provider.isConfigured() && canPay(row),
    limits: PLANS[plan].limits,
    usage,
    pro: { name: PLANS.pro.name, pricePkr: PLANS.pro.pricePkr, interval: PLANS.pro.interval,
           periodDays: PRO_PERIOD_DAYS, limits: PLANS.pro.limits },
    free: { name: PLANS.free.name, limits: PLANS.free.limits },
    paymentsEnabled: provider.isConfigured(),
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
 * Record JazzCash's answer and, when it made this landowner Pro, say so.
 * `notifyFailure`: a payment that fails later (found by the job) is told by
 * notification; one that fails while the app waits is shown there instead.
 */
async function settle(payment, result, { notifyFailure = false } = {}) {
  const before = await repo.find(payment.user_id);
  const after = await repo.settlePayment(payment.txn_ref_no, result, PRO_PERIOD_DAYS);
  if (after) {
    await announce(payment.user_id, before, after);
  } else if (result.status === 'failed' && notifyFailure) {
    await notifications.notify(payment.user_id, 'billing_payment_failed', {
      title: 'Your JazzCash payment for Pro did not go through',
      body: result.message
        ? `JazzCash said: ${result.message}. You can try again in Billing & plan.`
        : 'You can try again in Billing & plan.',
      entityType: 'billing',
    });
  }
}

/**
 * Ask JazzCash how a pending payment went, and settle it. A payment JazzCash
 * has no record of, or that nobody approved within a day, is closed as failed
 * so it stops blocking a new attempt.
 */
async function settlePending(payment, opts) {
  let result = await provider.inquire(payment.txn_ref_no);
  const age = Date.now() - new Date(payment.created_at).getTime();
  if (result.status === 'unknown' && result.code && age > UNKNOWN_GIVE_UP_MS) {
    result = { ...result, status: 'failed', message: 'JazzCash has no record of this payment' };
  } else if (result.status !== 'paid' && result.status !== 'failed' && age > PENDING_GIVE_UP_MS) {
    result = { ...result, status: 'failed', message: 'The payment was not approved in time' };
  }
  if (result.status !== 'unknown') await settle(payment, result, opts);
  return result;
}

/**
 * Pay for one prepaid period of Pro from a JazzCash mobile account. The
 * landowner approves it on their phone with their MPIN while this waits.
 * Never takes the amount, the reference or the outcome from the app.
 */
async function pay(userId, { mobileNumber, cnicLast6 }) {
  if (!provider.isConfigured()) throw notConfigured();
  const row = await repo.find(userId);
  if (row?.granted_by_admin) {
    throw httpError(409, 'Your Pro plan is given by the Cropsify team — there is nothing to pay');
  }
  if (!canPay(row)) {
    throw httpError(409, `Pro is already paid until ${dateWords(row.paid_until)}`);
  }

  const waiting = await repo.latestPending(userId);
  if (waiting) {
    const outcome = await settlePending(waiting);
    if (outcome.status === 'paid') {
      return { payment: paymentView(waiting, outcome), billing: await getBilling(userId) };
    }
    const age = Date.now() - new Date(waiting.created_at).getTime();
    if (outcome.status !== 'failed' && age < PENDING_BLOCK_MS) {
      throw httpError(409, 'A payment is already waiting for your approval in JazzCash',
        { code: 'PAYMENT_PENDING' });
    }
  }

  const payment = await repo.createPayment({
    userId,
    txnRefNo: newTxnRefNo(),
    amountPkr: PLANS.pro.pricePkr,
    walletLabel: provider.maskWallet(mobileNumber),
  });
  const result = await provider.chargeWallet({
    txnRefNo: payment.txn_ref_no,
    amountPkr: payment.amount_pkr,
    mobileNumber,
    cnicLast6,
    description: `${PLANS.pro.name} ${PRO_PERIOD_DAYS} days`,
  });
  await settle(payment, result);
  return { payment: paymentView(payment, result), billing: await getBilling(userId) };
}

/**
 * The app asks again while a payment is pending: the server asks JazzCash.
 * With nothing pending it is just the billing screen.
 */
async function refresh(userId) {
  const pending = await repo.latestPending(userId);
  if (!pending) return { payment: null, billing: await getBilling(userId) };
  if (!provider.isConfigured()) throw notConfigured();
  const result = await settlePending(pending);
  return { payment: paymentView(pending, result), billing: await getBilling(userId) };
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

/** Payments nobody has heard back about: ask JazzCash. */
async function settleStale({ userIds = null } = {}) {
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
      body: `Renew in Billing & plan to keep room for ${PLANS.pro.limits.parcels} parcels. `
        + 'Pro does not renew by itself.',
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
  pay,
  refresh,
  settleStale,
  remindExpiring,
  notifyExpired,
  grant,
};
