const { Router } = require('express');
const controller = require('./agents.controller');
const v = require('./agents.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');
const { idempotent } = require('../../middleware/idempotency.middleware');

/**
 * Mounted at /api/v1/agents: the AI farm agent for the people on a parcel.
 * Anyone who can see a parcel reads its inbox; only its landowner decides
 * (the service answers 404 to anyone else). Approving needs an Idempotency-Key.
 */
const router = Router();
router.use(authenticate);

router.post('/run', authorize('landowner', 'manager'), v.runNowValidator, validate, controller.runNow);
router.get('/inbox', authorize('landowner', 'manager'), v.inboxValidator, validate, controller.inbox);
router.post('/actions/:id/approve', authorize('landowner'), v.requireIdempotencyKey, idempotent,
  v.actionIdValidator, validate, controller.approve);
router.post('/actions/:id/reject', authorize('landowner'), idempotent, v.rejectValidator, validate, controller.reject);

module.exports = router;
