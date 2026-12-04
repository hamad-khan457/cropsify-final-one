const { body, param, query } = require('express-validator');
const { TRIGGERS } = require('./agents.queue');

const runNowValidator = [
  body('parcelId').isUUID().withMessage('A valid parcel id is required'),
];

const inboxValidator = [
  query('parcelId').optional().isUUID().withMessage('parcelId must be a valid id'),
];

const actionIdValidator = [
  param('id').isUUID().withMessage('A valid agent action id is required'),
];

const rejectValidator = [
  ...actionIdValidator,
  body('note').optional({ nullable: true }).isString().trim().isLength({ max: 500 })
    .withMessage('The note can be at most 500 characters'),
];

const listRunsValidator = [
  query('parcelId').optional().isUUID().withMessage('parcelId must be a valid id'),
  query('status').optional().isIn(['queued', 'running', 'done', 'failed', 'skipped']).withMessage('Unknown status'),
  query('limit').optional().isInt({ min: 1, max: 200 }).withMessage('limit must be 1-200'),
  query('offset').optional().isInt({ min: 0 }).withMessage('offset must be 0 or more'),
];

const runIdValidator = [
  param('id').isUUID().withMessage('A valid run id is required'),
];

const simulateValidator = [
  body('parcelId').isUUID().withMessage('A valid parcel id is required'),
  body('trigger').isIn(TRIGGERS).withMessage(`trigger must be one of: ${TRIGGERS.join(', ')}`),
  body('values').optional().isObject().withMessage('values must be an object'),
  body('reason').optional({ nullable: true }).isString().trim().isLength({ min: 3, max: 480 })
    .withMessage('The reason must be 3-480 characters'),
];

/** Approving changes the farm: the app sends a key so a retried tap acts once. */
function requireIdempotencyKey(req, res, next) {
  if (req.get('Idempotency-Key')) return next();
  const message = 'An Idempotency-Key header is required to decide an agent action';
  return res.status(422).json({ success: false, message, errors: [{ field: 'Idempotency-Key', message }] });
}

module.exports = {
  runNowValidator, inboxValidator, actionIdValidator, rejectValidator, listRunsValidator, runIdValidator,
  simulateValidator, requireIdempotencyKey,
};
