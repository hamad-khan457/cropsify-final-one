const { Router } = require('express');
const controller = require('./admin.controller');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize }    = require('../../middleware/role.middleware');
const { body }         = require('express-validator');
const { validate }     = require('../../middleware/validate.middleware');

const router = Router();

router.use(authenticate, authorize('admin'));

router.get('/stats',          controller.getStats);

// Platform-wide oversight. Separate from the landowner-facing reports because
// those scope to the caller's own parcels, and an admin has none — these span
// every account, which is why they sit behind authorize('admin') and nowhere
// else. All read-only: the panel oversees, it does not reach into a farm.
router.get('/insights/tasks',    controller.taskInsights);
router.get('/insights/finance',  controller.financeInsights);
router.get('/insights/activity', controller.platformActivity);
router.get('/insights/jobs',     controller.jobHealth);
router.get('/users',          controller.listUsers);
router.get('/users/:id',      controller.getUserById);
router.patch(
  '/users/:id/status',
  [body('isActive').isBoolean().withMessage('isActive must be boolean')],
  validate,
  controller.setUserStatus,
);

module.exports = router;