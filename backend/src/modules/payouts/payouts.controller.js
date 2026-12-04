const transfers = require('./transfers.service');
const accounts = require('./payout.accounts.service');
const admin = require('./payouts.admin.service');
const { success } = require('../../utils/response.utils');
const { renderPage } = require('../billing/billing.return.page');

const wrap = (fn) => async (req, res, next) => {
  try {
    return await fn(req, res);
  } catch (err) {
    return next(err);
  }
};

const STATUS_WORDS = {
  awaiting_payment: 'Waiting for Safepay',
  payment_failed: 'The payment did not go through',
  sending: 'Paid — sending to the manager',
  sent: 'Sent to the manager',
  received: 'Received',
};

// ── Landowner ────────────────────────────────────────────────────────────────

const checkout = wrap(async (req, res) => {
  const data = await transfers.startCheckout(req.user.sub, req.params.id, { kind: req.body.kind || 'payment' });
  return success(res, data, data.removed ? 'Manager removed — nothing was owed' : 'Checkout ready', 201);
});

const refresh = wrap(async (req, res) => {
  const transfer = await transfers.refresh(req.user.sub, req.params.id);
  return success(res, { transfer }, STATUS_WORDS[transfer.status] || transfer.statusLabel);
});

const getOne = wrap(async (req, res) => success(res, await transfers.getOne(req.user.sub, req.params.id), 'Payment fetched'));

const cancel = wrap(async (req, res) => {
  const transfer = await transfers.cancel(req.user.sub, req.params.id);
  return success(res, { transfer }, 'Payment cancelled');
});

// ── Manager ──────────────────────────────────────────────────────────────────

const getAccount = wrap(async (req, res) => success(res, await accounts.getMine(req.user.sub), 'Payout details fetched'));

const saveAccount = wrap(async (req, res) => {
  const data = await accounts.saveMine(req.user.sub, req.body, req.user.role);
  return success(res, data, data.pending ? 'Code sent' : 'Payout details saved');
});

const verifyAccount = wrap(async (req, res) => success(res, await accounts.verifyMine(req.user.sub, req.body), 'Payout details saved'));

const received = wrap(async (req, res) => {
  const transfer = await transfers.confirmReceived(req.user.sub, req.params.id);
  return success(res, { transfer }, 'Marked as received');
});

const notReceived = wrap(async (req, res) => {
  const transfer = await transfers.reportNotReceived(req.user.sub, req.params.id, req.body);
  return success(res, { transfer }, 'Reported to Cropsify support');
});

// ── Safepay's side: the browser coming back. No login. ───────────────────────

// One return URL for both kinds of payment: our order id says which —
// M… a manager payment (transfers), W… workers' wages (wages module).
function returnPage(cancelled) {
  return async (req, res) => {
    const forWages = `${req.params.ref || ''}`.startsWith('W');
    let r;
    try {
      r = forWages
        ? await require('../wages/wages.payouts.service').checkoutReturn(req.params.ref, { tracker: req.query.tracker, cancelled })
        : await transfers.checkoutReturn(req.params.ref, { tracker: req.query.tracker, cancelled });
    } catch (err) {
      console.error('[payouts] return page could not settle', { ref: req.params.ref, message: err.message });
      r = { status: 'pending' };
    }
    const amount = r.amountPkr ? `Rs ${Number(r.amountPkr).toLocaleString('en-US')}` : 'The payment';
    const to = forWages
      ? `${r.workerCount || 'the'} worker${r.workerCount === 1 ? '' : 's'}`
      : (r.managerName || 'your manager');
    const words = {
      paid: { kicker: 'Payment received', title: `${amount} paid`, color: 'moss',
        body: forWages
          ? `Cropsify is paying ${to} now, each to their own account. You will be told when every one is paid.`
          : `Cropsify is sending it to ${to} now. You will be told when it arrives.` },
      pending: { kicker: 'Almost there', title: 'Waiting for Safepay', color: 'brass',
        body: 'Safepay has not confirmed the payment yet. Go back to Cropsify — it updates as soon as it does.' },
      failed: { kicker: 'Not paid', title: 'The payment did not go through', color: 'clay',
        body: forWages ? 'Nothing was charged. You can pay again from the wage request in the app.'
          : 'Nothing was charged. You can pay again from the manager’s page in the app.' },
      unknown: { kicker: 'Cropsify', title: 'Payment not found', color: 'clay',
        body: 'This link does not match a payment. Open the manager’s page in the app to see where things stand.' },
    }[r.status] || null;
    res.set('Cache-Control', 'no-store').type('html').send(renderPage(words || {
      kicker: 'Cropsify', title: 'Payment not found', color: 'clay', body: 'Open the app to see where things stand.',
    }));
  };
}

// ── Admin ────────────────────────────────────────────────────────────────────

const adminList = wrap(async (req, res) => success(res, await admin.list(req.query), 'Payouts fetched'));
const adminDetail = wrap(async (req, res) => success(res, await admin.detail(req.params.id), 'Payout fetched'));
const adminRetry = wrap(async (req, res) => success(res, await admin.retry(req.user, req.params.id, req.body), 'Payout retried'));
const adminManual = wrap(async (req, res) => success(res, await admin.payManually(req.user, req.params.id, req.body), 'Recorded as paid by hand'));
const adminResolve = wrap(async (req, res) => success(res, await admin.resolve(req.user, req.params.id, req.body), 'Issue closed'));
const adminEmail = wrap(async (req, res) => success(res, await admin.email(req.user, req.params.id, req.body), 'Email sent'));

module.exports = {
  checkout, refresh, getOne, cancel, getAccount, saveAccount, verifyAccount, received, notReceived,
  returnPage: returnPage(false), cancelPage: returnPage(true),
  adminList, adminDetail, adminRetry, adminManual, adminResolve, adminEmail,
};
