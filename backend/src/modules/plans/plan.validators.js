const { body, param, query } = require('express-validator');

const PLAN_STATUSES = ['active', 'awaiting_manager', 'completed', 'abandoned'];
const ACTIVITY_STATUSES = ['pending', 'task_created', 'done', 'skipped'];
const PRIORITIES = ['high', 'medium', 'low'];

const planIdValidator = [
  param('id').isUUID().withMessage('A valid plan id is required'),
];

const activityIdValidator = [
  param('id').isUUID().withMessage('A valid activity id is required'),
];

const listPlansValidator = [
  query('parcelId').optional().isUUID().withMessage('A valid parcelId is required'),
  query('status').optional().isIn(PLAN_STATUSES)
    .withMessage(`status must be one of: ${PLAN_STATUSES.join(', ')}`),
];

const calendarValidator = [
  query('parcelId').optional().isUUID().withMessage('A valid parcelId is required'),
  query('from').optional().isISO8601().withMessage('from must be a date'),
  query('to').optional().isISO8601().withMessage('to must be a date'),
  query('status').optional().isIn(ACTIVITY_STATUSES),
];

const rescheduleValidator = [
  ...activityIdValidator,
  body('scheduledDate').isISO8601().withMessage('scheduledDate must be a date'),
  // The original date is kept forever, so a move without a reason leaves the
  // difference between plan and reality visible but unexplained.
  body('reason').trim().notEmpty().withMessage('Say why this is moving')
    .isLength({ min: 3, max: 1000 }),
];

const activityStatusValidator = [
  ...activityIdValidator,
  body('status').isIn(ACTIVITY_STATUSES)
    .withMessage(`status must be one of: ${ACTIVITY_STATUSES.join(', ')}`),
];

const createTaskValidator = [
  ...activityIdValidator,
  body('title').optional().trim().notEmpty().isLength({ max: 200 }),
  body('instructions').optional().trim().isLength({ max: 5000 }),
  body('priority').optional().isIn(PRIORITIES),
  body('assignedTo').optional({ nullable: true }).isUUID(),
];

module.exports = {
  planIdValidator, activityIdValidator, listPlansValidator, calendarValidator,
  rescheduleValidator, activityStatusValidator, createTaskValidator,
  PLAN_STATUSES, ACTIVITY_STATUSES,
};
