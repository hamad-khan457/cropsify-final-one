const { Router } = require('express');
const controller = require('./billing.controller');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');

const router = Router();

// Only landowners have a plan. Managers and workers work on a landowner's
// parcels under that landowner's plan, and have nothing to pay for.
// Safepay's side (return pages, webhook) has no login: billing.public.routes.js.
router.use(authenticate, authorize('landowner'));

router.get('/',          controller.get);
router.post('/checkout', controller.checkout);
router.post('/refresh',  controller.refresh);

module.exports = router;
