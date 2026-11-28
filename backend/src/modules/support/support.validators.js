const { body, param, query } = require('express-validator');
const { TOPICS } = require('./support.service');

const ROLES = ['landowner', 'manager', 'worker'];
const CATEGORIES = ['getting_started', 'account', 'tasks', 'attendance_wages', 'finance', 'billing', 'farm', 'app'];

const ticketId = param('id').isUUID().withMessage('A valid request id is required');
const attachmentId = body('attachmentId').optional({ values: 'null' }).isUUID()
  .withMessage('attachmentId must be an uploaded file id');

const createTicketValidator = [
  body('topic').isIn(TOPICS).withMessage('Choose what your request is about'),
  body('subject').isString().trim().isLength({ min: 3, max: 140 })
    .withMessage('Give your request a short title (3–140 characters)'),
  body('message').isString().trim().isLength({ min: 10, max: 4000 })
    .withMessage('Describe the problem in at least 10 characters'),
  body('diagnostics').optional({ values: 'null' }).isObject()
    .withMessage('diagnostics must be an object'),
  attachmentId,
];

const replyValidator = [
  ticketId,
  body('body').isString().trim().isLength({ min: 1, max: 4000 })
    .withMessage('Write a message (up to 4000 characters)'),
  attachmentId,
];

const rateValidator = [
  ticketId,
  body('rating').isInt({ min: 1, max: 5 }).withMessage('Rate from 1 to 5 stars').toInt(),
  body('note').optional({ values: 'null' }).isString().trim().isLength({ max: 500 })
    .withMessage('Keep the note under 500 characters'),
];

// --- admin ----------------------------------------------------------------

const queueValidator = [
  query('status').optional().isIn(['active', 'open', 'answered', 'resolved'])
    .withMessage('status must be active, open, answered or resolved'),
  query('priority').optional().isIn(['urgent', 'medium', 'low'])
    .withMessage('priority must be urgent, medium or low'),
  query('q').optional().isString().trim().isLength({ max: 100 }),
  query('limit').optional().isInt({ min: 1, max: 100 }).toInt(),
  query('offset').optional().isInt({ min: 0 }).toInt(),
];

const adminReplyValidator = [
  ticketId,
  body('body').isString().trim().isLength({ min: 1, max: 4000 })
    .withMessage('Write a reply (up to 4000 characters)'),
];

const resolveValidator = [
  ticketId,
  body('note').optional({ values: 'falsy' }).isString().trim().isLength({ max: 4000 }),
];

const faqFields = (required) => {
  const req = (chain) => (required ? chain : chain.optional());
  return [
    req(body('category')).isIn(CATEGORIES).withMessage(`category must be one of: ${CATEGORIES.join(', ')}`),
    req(body('roles')).isArray({ min: 1 }).withMessage('Choose at least one role'),
    body('roles.*').isIn(ROLES).withMessage('roles may be landowner, manager or worker'),
    req(body('question')).isString().trim().isLength({ min: 3, max: 300 })
      .withMessage('The question needs 3–300 characters'),
    req(body('answer')).isString().trim().isLength({ min: 3, max: 4000 })
      .withMessage('The answer needs 3–4000 characters'),
    body('questionUr').optional({ values: 'null' }).isString().trim().isLength({ max: 300 }),
    body('answerUr').optional({ values: 'null' }).isString().trim().isLength({ max: 4000 }),
    body('sortOrder').optional().isInt({ min: 0, max: 10000 }).toInt(),
    body('isPublished').optional().isBoolean().toBoolean(),
  ];
};

const createFaqValidator = [
  body('slug').optional().isString().trim().matches(/^[a-z0-9-]{3,80}$/)
    .withMessage('slug may use a–z, 0–9 and dashes'),
  ...faqFields(true),
];

const updateFaqValidator = [
  param('id').isUUID().withMessage('A valid FAQ id is required'),
  ...faqFields(false),
];

module.exports = {
  ticketIdValidator: [ticketId],
  createTicketValidator, replyValidator, rateValidator,
  queueValidator, adminReplyValidator, resolveValidator, createFaqValidator, updateFaqValidator,
};
