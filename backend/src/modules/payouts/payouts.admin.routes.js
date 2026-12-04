const { Router } = require('express');
const controller = require('./payouts.controller');
const v = require('./payouts.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');

/**
 * Mounted at /api/v1/admin/payouts: who got paid and who did not, the admin's
 * ways out of an issue — retry, pay by hand, close it — and emailing the
 * manager or landowner about it.
 */
const router = Router();
router.use(authenticate, authorize('admin'));

router.get('/', v.adminListValidator, validate, controller.adminList);
router.get('/:id', v.transferIdValidator, validate, controller.adminDetail);
router.post('/:id/retry', v.adminRetryValidator, validate, controller.adminRetry);
router.post('/:id/manual', v.adminManualValidator, validate, controller.adminManual);
router.post('/:id/resolve', v.adminResolveValidator, validate, controller.adminResolve);
router.post('/:id/email', v.adminEmailValidator, validate, controller.adminEmail);

module.exports = router;
