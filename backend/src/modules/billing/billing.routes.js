const { Router } = require('express');
const controller = require('./billing.controller');
const { payValidator } = require('./billing.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');

const router = Router();

// Only landowners have a plan. Managers and workers work on a landowner's
// parcels under that landowner's plan, and have nothing to pay for.
router.use(authenticate, authorize('landowner'));

router.get('/',          controller.get);
router.post('/pay',      payValidator, validate, controller.pay);
router.post('/refresh',  controller.refresh);

module.exports = router;
