const { body, param, query } = require('express-validator');

const PRIORITIES = ['high', 'medium', 'low'];
const STATUSES = ['pending', 'in_progress', 'done', 'pending_review', 'approved',
                  'needs_redo', 'cancelled'];
const RECURRENCES = ['none', 'daily', 'weekly', 'monthly'];

const taskIdValidator = [
  param('id').isUUID().withMessage('A valid task id is required'),
];

const createTaskValidator = [
  body('parcelId').isUUID().withMessage('A valid parcelId is required'),
  body('title').trim().notEmpty().withMessage('A task title is required')
    .isLength({ max: 200 }).withMessage('Title must be under 200 characters'),
  body('instructions').optional().trim().isLength({ max: 5000 }),
  body('successCriteria').optional().trim().isLength({ max: 1000 }),
  body('priority').optional().isIn(PRIORITIES)
    .withMessage(`priority must be one of: ${PRIORITIES.join(', ')}`),
  body('dueAt').optional({ nullable: true }).isISO8601()
    .withMessage('dueAt must be an ISO 8601 timestamp'),
  body('assignedTo').optional({ nullable: true }).isUUID()
    .withMessage('assignedTo must be a valid user id'),
  body('blockedBy').optional({ nullable: true }).isUUID()
    .withMessage('blockedBy must be a valid task id'),
  body('recurrence').optional().isIn(RECURRENCES)
    .withMessage(`recurrence must be one of: ${RECURRENCES.join(', ')}`),
  body('scanId').optional({ nullable: true }).isUUID()
    .withMessage('scanId must be a valid scan id'),
];

const updateTaskValidator = [
  ...taskIdValidator,
  body('title').optional().trim().notEmpty().withMessage('Title cannot be empty')
    .isLength({ max: 200 }),
  body('instructions').optional().trim().isLength({ max: 5000 }),
  body('successCriteria').optional().trim().isLength({ max: 1000 }),
  body('priority').optional().isIn(PRIORITIES),
  body('dueAt').optional({ nullable: true }).isISO8601(),
  body('assignedTo').optional({ nullable: true }).isUUID(),
];

const statusValidator = [
  ...taskIdValidator,
  body('status').isIn(STATUSES).withMessage(`status must be one of: ${STATUSES.join(', ')}`),
  body('note').optional().trim().isLength({ max: 1000 }),
];

const submitValidator = [
  ...taskIdValidator,
  body('note').optional().trim().isLength({ max: 1000 }),
];

const rejectValidator = [
  ...taskIdValidator,
  // FR5.9 makes the reason mandatory. Checked here for shape and again in the
  // service, so the rule survives this route being remounted or bypassed.
  body('reason').trim().notEmpty().withMessage('Tell the manager what needs redoing')
    .isLength({ min: 3, max: 1000 }).withMessage('The reason must be at least 3 characters'),
];

const subtaskValidator = [
  ...taskIdValidator,
  body('title').trim().notEmpty().withMessage('A subtask title is required')
    .isLength({ max: 200 }),
  body('details').optional().trim().isLength({ max: 2000 }),
  body('assignedWorkerId').optional({ nullable: true }).isUUID()
    .withMessage('assignedWorkerId must be a valid user id'),
  body('sortOrder').optional().isInt({ min: 0, max: 999 }),
];

const commentValidator = [
  param('id').isUUID().withMessage('A valid task id is required'),
  body('body').isString().withMessage('Write a comment').bail()
    .trim().isLength({ min: 1, max: 1000 }).withMessage('A comment is 1 to 1000 characters'),
];

const subtaskIdValidator = [
  param('id').isUUID().withMessage('A valid subtask id is required'),
];

const updateSubtaskValidator = [
  ...subtaskIdValidator,
  body('title').optional().trim().notEmpty().isLength({ max: 200 }),
  body('details').optional().trim().isLength({ max: 2000 }),
  body('assignedWorkerId').optional({ nullable: true }).isUUID(),
  body('isDone').optional().isBoolean().withMessage('isDone must be true or false'),
];

// The worker's own job: the next step, and the photo on the final one.
const jobStepValidator = [
  ...subtaskIdValidator,
  body('step').isInt({ min: 1, max: 100 }).withMessage('Say which step is done').toInt(),
];

const jobProofValidator = [
  ...subtaskIdValidator,
  body('attachmentId').isUUID().withMessage('Take the photo first'),
];

const attachProofValidator = [
  ...taskIdValidator,
  body('attachmentId').isUUID().withMessage('A valid attachmentId is required'),
];

const listTasksValidator = [
  query('parcelId').optional().isUUID().withMessage('A valid parcelId is required'),
  query('assignedTo').optional().isUUID(),
  query('status').optional(),
  query('overdue').optional().isBoolean(),
  query('limit').optional().isInt({ min: 1, max: 100 }),
  query('offset').optional().isInt({ min: 0 }),
];

const reportValidator = [
  query('parcelId').optional().isUUID(),
  query('from').optional().isISO8601(),
  query('to').optional().isISO8601(),
];

const templateValidator = [
  body('title').trim().notEmpty().withMessage('A template title is required').isLength({ max: 200 }),
  body('instructions').optional().trim().isLength({ max: 5000 }),
  body('successCriteria').optional().trim().isLength({ max: 1000 }),
  body('priority').optional().isIn(PRIORITIES),
];

const removeProofValidator = [
  ...taskIdValidator,
  param('attachmentId').isUUID().withMessage('A valid attachment id is required'),
];

module.exports = {
  removeProofValidator,
  taskIdValidator, createTaskValidator, updateTaskValidator, statusValidator,
  submitValidator, rejectValidator, subtaskValidator, subtaskIdValidator,
  updateSubtaskValidator, attachProofValidator, listTasksValidator, reportValidator,
  jobStepValidator, jobProofValidator,
  templateValidator, commentValidator, PRIORITIES, STATUSES, RECURRENCES,
};
