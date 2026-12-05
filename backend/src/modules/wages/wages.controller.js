const wages = require('./wages.service');
const payouts = require('./wages.payouts.service');
const admin = require('./wages.admin.service');
const { success } = require('../../utils/response.utils');

const wrap = (fn) => async (req, res, next) => {
  try {
    return await fn(req, res);
  } catch (err) {
    return next(err);
  }
};

// ── Manager ──────────────────────────────────────────────────────────────────

const preview = wrap(async (req, res) => success(res, await wages.preview(req.user.sub, req.query), 'Wages worked out'));

const create = wrap(async (req, res) => {
  const request = await wages.create(req.user.sub, req.body);
  return success(res, { request }, 'Wage request sent to the landowner', 201);
});

const withdraw = wrap(async (req, res) => {
  const request = await wages.withdraw(req.user.sub, req.params.id);
  return success(res, { request }, 'Wage request withdrawn');
});

const cashPaid = wrap(async (req, res) => {
  const line = await wages.markCashPaid(req.user.sub, req.params.id);
  return success(res, { line }, 'Marked as paid in cash');
});

/** What one worker is owed now — the manager's Pay card. */
const owed = wrap(async (req, res) => success(res, { owed: await wages.owed(req.user.sub, req.params.workerId) }, 'Wages owed worked out'));

/** Pay one worker directly; with `settle`, also remove them once paid. */
const payWorker = wrap(async (req, res) => {
  const data = await wages.payWorker(req.user.sub, req.params.workerId,
    { method: req.body.method, settle: req.body.settle === true || req.body.settle === 'true' });
  const message = data.checkoutUrl ? 'Pay on the Safepay page'
    : data.removed ? 'Paid and removed' : 'Paid';
  return success(res, data, message, 201);
});

// ── Landowner and manager ────────────────────────────────────────────────────

const list = wrap(async (req, res) => success(res, await wages.list(req.user, req.query), 'Wage requests fetched'));

const getOne = wrap(async (req, res) => success(res, await wages.getOne(req.user.sub, req.params.id), 'Wage request fetched'));

const refresh = wrap(async (req, res) => {
  const request = await payouts.refresh(req.user.sub, req.params.id);
  return success(res, { request }, request.statusLabel);
});

// ── Landowner ────────────────────────────────────────────────────────────────

const approve = wrap(async (req, res) => {
  const data = await payouts.approveAndPay(req.user.sub, req.params.id);
  return success(res, data, data.checkoutUrl ? 'Checkout ready' : 'Wage request approved', data.checkoutUrl ? 201 : 200);
});

const reject = wrap(async (req, res) => {
  const request = await wages.reject(req.user.sub, req.params.id, req.body);
  return success(res, { request }, 'Wage request rejected');
});

const cancelCheckout = wrap(async (req, res) => {
  const request = await payouts.cancelCheckout(req.user.sub, req.params.id);
  return success(res, { request }, 'Payment cancelled');
});

// ── Worker ───────────────────────────────────────────────────────────────────

const mine = wrap(async (req, res) => success(res, await wages.mine(req.user.sub), 'Wages fetched'));

const received = wrap(async (req, res) => {
  const line = await wages.confirmReceived(req.user.sub, req.params.id);
  return success(res, { line }, 'Marked as received');
});

const notReceived = wrap(async (req, res) => {
  const line = await wages.reportNotReceived(req.user.sub, req.params.id, req.body);
  return success(res, { line }, 'Reported to Cropsify support');
});

// ── Admin ────────────────────────────────────────────────────────────────────

const adminList = wrap(async (req, res) => success(res, await admin.list(req.query), 'Wage payouts fetched'));
const adminDetail = wrap(async (req, res) => success(res, await admin.detail(req.params.id), 'Wage payout fetched'));
const adminRetry = wrap(async (req, res) => success(res, await admin.retry(req.user, req.params.id, req.body), 'Payout retried'));
const adminManual = wrap(async (req, res) => success(res, await admin.payManually(req.user, req.params.id, req.body), 'Recorded as paid by hand'));
const adminResolve = wrap(async (req, res) => success(res, await admin.resolve(req.user, req.params.id, req.body), 'Issue closed'));
const adminResolveRequest = wrap(async (req, res) => {
  const request = await admin.resolveRequest(req.user, req.params.id, req.body);
  return success(res, { request }, 'Issue closed');
});

module.exports = {
  preview, create, withdraw, cashPaid, owed, payWorker, list, getOne, refresh, approve, reject, cancelCheckout,
  mine, received, notReceived,
  adminList, adminDetail, adminRetry, adminManual, adminResolve, adminResolveRequest,
};
