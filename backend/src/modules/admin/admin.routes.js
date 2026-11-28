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
// M10 FE-1: several accounts at once, with one reason (each still audited and emailed).
router.post(
  '/users/bulk-status',
  [
    body('userIds').isArray({ min: 1, max: 100 }).withMessage('Choose 1 to 100 accounts'),
    body('userIds.*').isUUID().withMessage('Each id must be a UUID'),
    body('isActive').isBoolean().withMessage('isActive must be boolean').toBoolean(),
    body('reason').trim().isLength({ min: 5, max: 500 })
      .withMessage('Say why, in at least 5 characters — each user will see this'),
  ],
  validate,
  controller.bulkSetUserStatus,
);
// M10 FE-1: account recovery — a reset link or code, to the account's own email.
router.post(
  '/users/:id/recovery',
  [
    param('id').isUUID().withMessage('id must be a UUID'),
    body('method').isIn(['reset_link', 'reset_code']).withMessage('method is reset_link or reset_code'),
    body('reason').trim().isLength({ min: 5, max: 500 })
      .withMessage('Say why, in at least 5 characters (kept in the audit log)'),
  ],
  validate,
  controller.sendRecovery,
);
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
    query('action').optional().isIn(require('./admin.audit.repository').ACTIONS).withMessage('Unknown action'),
    query('targetId').optional().isUUID().withMessage('targetId must be a UUID'),
    query('page').optional().isInt({ min: 1 }),
    query('limit').optional().isInt({ min: 1, max: 100 }),
  ],
  validate,
  controller.listAudit,
);

module.exports = router;