const { Router } = require('express');
const controller = require('./admin.controller');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize }    = require('../../middleware/role.middleware');
const { body, param, query } = require('express-validator');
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
  [
    param('id').isUUID().withMessage('id must be a UUID'),
    body('isActive').isBoolean().withMessage('isActive must be boolean').toBoolean(),
    // FR10.7: the reason is mandatory both ways, and it is emailed to the user.
    body('reason').trim().isLength({ min: 5, max: 500 })
      .withMessage('Say why, in at least 5 characters — the user will see this'),
  ],
  validate,
  controller.setUserStatus,
);
// Pro without payment — the fallback when Safepay is not set up or unreachable.
router.put(
  '/users/:id/plan',
  [
    param('id').isUUID().withMessage('id must be a UUID'),
    body('pro').isBoolean().withMessage('pro must be true or false').toBoolean(),
  ],
  validate,
  controller.setUserPlan,
);

// The manager salary scale: monthly salary by parcel-area band. Publishing adds
// a version (the list is the history); nothing edits or deletes one.
router.get('/manager-salary-scale', controller.getSalaryScale);
router.post(
  '/manager-salary-scale',
  [
    body('bands').isArray({ min: 1, max: 20 }).withMessage('Add at least one area band'),
    body('note').trim().isLength({ min: 3, max: 500 }).withMessage('Say why the scale is changing'),
  ],
  validate,
  controller.publishSalaryScale,
);

// NFR-S5: every recorded admin action, newest first. Read-only — the table
// itself refuses UPDATE and DELETE.
router.get(
  '/audit',
  [
    query('action').optional().isIn(['user.deactivate', 'user.activate', 'plan.grant', 'plan.revoke',
      'salary_scale.publish']).withMessage('Unknown action'),
    query('targetId').optional().isUUID().withMessage('targetId must be a UUID'),
    query('page').optional().isInt({ min: 1 }),
    query('limit').optional().isInt({ min: 1, max: 100 }),
  ],
  validate,
  controller.listAudit,
);

module.exports = router;