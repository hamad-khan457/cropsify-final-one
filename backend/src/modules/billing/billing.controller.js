const service = require('./billing.service');
const { success } = require('../../utils/response.utils');

const PAY_WORDS = {
  paid: 'Payment received',
  pending: 'Waiting for your approval in JazzCash',
  failed: 'The payment did not go through',
};

async function get(req, res, next) {
  try {
    return success(res, await service.getBilling(req.user.sub), 'Plan fetched');
  } catch (err) { next(err); }
}

async function pay(req, res, next) {
  try {
    const { mobileNumber, cnicLast6 } = req.body;
    const result = await service.pay(req.user.sub, { mobileNumber, cnicLast6 });
    return success(res, result, PAY_WORDS[result.payment.status] || 'Payment recorded');
  } catch (err) { next(err); }
}

async function refresh(req, res, next) {
  try {
    const result = await service.refresh(req.user.sub);
    return success(res, result, result.payment ? PAY_WORDS[result.payment.status] : 'Plan fetched');
  } catch (err) { next(err); }
}

module.exports = { get, pay, refresh };
