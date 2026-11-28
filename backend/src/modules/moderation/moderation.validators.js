const { body, param, query } = require('express-validator');

const REASON = (field, what) => body(field).trim().isLength({ min: 5, max: 500 })
  .withMessage(`Say ${what}, in at least 5 characters`);

const reportValidator = [
  body('entityType').isIn(['message', 'profile_photo', 'worker_rating', 'manager_rating', 'task_comment'])
    .withMessage('You can report a message, a profile photo, a rating comment or a task comment'),
  body('entityId').isUUID().withMessage('entityId must be a UUID'),
  body('reason').trim().isLength({ min: 3, max: 500 })
    .withMessage('Say what is wrong with it, in at least 3 characters'),
];

const appealValidator = [
  param('id').isUUID().withMessage('id must be a UUID'),
  REASON('text', 'why the decision is wrong'),
];

const queueValidator = [
  query('status').optional().isIn(['queue', 'open', 'appealed', 'closed', 'all']).withMessage('Unknown status'),
  query('source').optional().isIn(['user', 'word_list']).withMessage('Unknown source'),
  query('entityType').optional()
    .isIn(['message', 'profile_photo', 'worker_rating', 'manager_rating', 'support_message'])
    .withMessage('Unknown content type'),
  query('page').optional().isInt({ min: 1 }),
  query('limit').optional().isInt({ min: 1, max: 100 }),
];

const resolveValidator = [
  param('id').isUUID().withMessage('id must be a UUID'),
  body('action').isIn(['dismiss', 'warn', 'hide']).withMessage('Choose dismiss, warn or hide'),
  // Every moderation decision reaches the audit log with its reason (NFR-S5).
  REASON('reason', 'why — it goes to the audit log and, for a warning or a hide, to the user'),
];

const appealDecisionValidator = [
  param('id').isUUID().withMessage('id must be a UUID'),
  body('decision').isIn(['uphold', 'overturn']).withMessage('Choose uphold or overturn'),
  REASON('reason', 'why — it goes to the audit log and to the user'),
];

module.exports = {
  reportValidator, appealValidator, queueValidator, resolveValidator, appealDecisionValidator,
};
