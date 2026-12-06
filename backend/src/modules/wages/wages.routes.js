const { Router } = require('express');
const controller = require('./wages.controller');
const v = require('./wages.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');

/**
 * Mounted at /api/v1/wages. Workers' wage requests: the manager asks, the
 * landowner approves and pays once through Safepay, Cropsify pays each worker.
 * A request is visible to its landowner and the manager who sent it; anyone
 * else gets 404 from the service.
 */
const router = Router();
router.use(authenticate);

// The worker's own wages and confirmations.
router.get('/mine', authorize('worker'), controller.mine);
router.post('/lines/:id/received', authorize('worker'), v.lineIdValidator, validate, controller.received);
router.post('/lines/:id/not-received', authorize('worker'), v.notReceivedValidator, validate, controller.notReceived);

// The manager works out and sends a request. Wages go through Cropsify only;
// cash-paid closes a cash line left from before that rule.
router.get('/preview', authorize('manager'), v.previewValidator, validate, controller.preview);
router.post('/requests', authorize('manager'), v.createValidator, validate, controller.create);
router.post('/requests/:id/withdraw', authorize('manager'), v.requestIdValidator, validate, controller.withdraw);
router.post('/lines/:id/cash-paid', authorize('manager'), v.lineIdValidator, validate, controller.cashPaid);

// The manager pays one worker directly, as a landowner pays a manager: what is
// owed now, then Pay (Safepay) or Pay & remove (`settle: true`).
router.get('/workers/:workerId/owed', authorize('manager'), v.workerIdValidator, validate, controller.owed);
router.post('/workers/:workerId/pay', authorize('manager'), v.payWorkerValidator, validate, controller.payWorker);

router.get('/requests', authorize('landowner', 'manager'), v.listValidator, validate, controller.list);
router.get('/requests/:id', authorize('landowner', 'manager'), v.requestIdValidator, validate, controller.getOne);
router.post('/requests/:id/refresh', authorize('landowner', 'manager'), v.requestIdValidator, validate, controller.refresh);

// The landowner decides.
router.post('/requests/:id/approve', authorize('landowner'), v.requestIdValidator, validate, controller.approve);
router.post('/requests/:id/reject', authorize('landowner'), v.rejectValidator, validate, controller.reject);
router.post('/requests/:id/cancel-checkout', authorize('landowner', 'manager'), v.requestIdValidator, validate,
  controller.cancelCheckout);

module.exports = router;
