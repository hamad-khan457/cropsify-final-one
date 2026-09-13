const { body } = require('express-validator');

const STATUSES = ['healthy', 'warning', 'danger'];

const submitScanValidator = [
  body('disease').trim().notEmpty().withMessage('Disease name is required')
    .isLength({ max: 150 }).withMessage('Disease name must be under 150 characters'),

  body('rawLabel').trim().notEmpty().withMessage('Raw label is required')
    .isLength({ max: 150 }).withMessage('Raw label must be under 150 characters'),

  body('confidence').isFloat({ min: 0, max: 100 }).withMessage('Confidence must be 0–100'),

  body('status').isIn(STATUSES).withMessage(`Status must be one of: ${STATUSES.join(', ')}`),

  body('crop').optional().trim().isLength({ max: 30 }),

  body('parcelId').optional().isUUID().withMessage('parcelId must be a valid UUID'),

  body('top5').optional().isArray().withMessage('top5 must be an array'),
];

module.exports = { submitScanValidator };
