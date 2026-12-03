const { Router } = require('express');
const controller = require('./wages.controller');
const v = require('./wages.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');

/**
 * Mounted at /api/v1/admin/wage-payouts: each worker's payout — who got paid
 * and who did not — and support's ways out of an issue: retry (or release a
 * flagged account), pay by hand with a slip, close it.
 */
const router = Router();
router.use(authenticate, authorize('admin'));

router.get('/', v.adminListValidator, validate, controller.adminList);
router.post('/requests/:id/resolve', v.adminResolveValidator, validate, controller.adminResolveRequest);
router.get('/:id', v.lineIdValidator, validate, controller.adminDetail);
router.post('/:id/retry', v.adminNoteValidator, validate, controller.adminRetry);
router.post('/:id/manual', v.adminManualValidator, validate, controller.adminManual);
router.post('/:id/resolve', v.adminResolveValidator, validate, controller.adminResolve);

module.exports = router;
