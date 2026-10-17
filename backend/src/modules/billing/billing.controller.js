const service = require('./billing.service');
const { success } = require('../../utils/response.utils');
const { renderReturnPage } = require('./billing.return.page');

const PAY_WORDS = {
  paid: 'Payment received',
  pending: 'Waiting for Safepay',
  failed: 'The payment did not go through',
};

async function get(req, res, next) {
  try {
    return success(res, await service.getBilling(req.user.sub), 'Plan fetched');
  } catch (err) { next(err); }
}

async function checkout(req, res, next) {
  try {
    return success(res, await service.startCheckout(req.user.sub), 'Checkout ready', 201);
  } catch (err) { next(err); }
}

async function refresh(req, res, next) {
  try {
    const result = await service.refresh(req.user.sub);
    return success(res, result, result.payment ? PAY_WORDS[result.payment.status] : 'Plan fetched');
  } catch (err) { next(err); }
}

// ── Safepay's side: the browser coming back, and webhooks. No login. ─────────

function returnPage(cancelled) {
  return async (req, res) => {
    let result;
    try {
      result = await service.checkoutReturn(req.params.ref, { tracker: req.query.tracker, cancelled });
    } catch (err) {
      console.error('[billing] return page could not settle', { ref: req.params.ref, message: err.message });
      result = { status: 'pending' };
    }
    res.set('Cache-Control', 'no-store').type('html').send(renderReturnPage(result));
  };
}

/** Raw body (express.raw), so the signature can be checked over the bytes Safepay sent. */
async function webhook(req, res, next) {
  try {
    const raw = Buffer.isBuffer(req.body) ? req.body : Buffer.from('');
    let body = null;
    try { body = JSON.parse(raw.toString('utf8')); } catch { body = null; }
    const result = await service.handleWebhook(raw, body, req.get('x-sfpy-signature'));
    return success(res, result, 'Received');
  } catch (err) { next(err); }
}

module.exports = {
  get,
  checkout,
  refresh,
  returnPage: returnPage(false),
  cancelPage: returnPage(true),
  webhook,
};
