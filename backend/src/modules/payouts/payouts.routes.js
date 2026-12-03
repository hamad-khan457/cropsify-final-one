const { Router } = require('express');
const controller = require('./payouts.controller');
const v = require('./payouts.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');

/**
 * Mounted at /api/v1/payouts. Paying a manager through Cropsify.
 * Safepay's side (return pages) has no login: payouts.public.routes.js.
 * Reads of one payment are open to its landowner and its manager — the
 * service returns 404 to anyone else.
 */
const router = Router();
router.use(authenticate);

// The payout account. A manager's is saved at once; a worker's waits for the
// code texted to their own phone (POST /account/verify).
router.get('/account', authorize('manager', 'worker'), controller.getAccount);
router.put('/account', authorize('manager', 'worker'), v.accountValidator, validate, controller.saveAccount);
router.post('/account/verify', authorize('worker'), v.verifyAccountValidator, validate, controller.verifyAccount);

// The landowner pays everything owed on an assignment (kind 'settlement' also removes the manager).
router.post('/assignments/:id/checkout', authorize('landowner'), v.checkoutValidator, validate, controller.checkout);

router.get('/transfers/:id', v.transferIdValidator, validate, controller.getOne);
router.post('/transfers/:id/refresh', v.transferIdValidator, validate, controller.refresh);
router.post('/transfers/:id/cancel', authorize('landowner'), v.transferIdValidator, validate, controller.cancel);
router.post('/transfers/:id/received', authorize('manager'), v.transferIdValidator, validate, controller.received);
router.post('/transfers/:id/not-received', authorize('manager'), v.notReceivedValidator, validate,
  controller.notReceived);

module.exports = router;
