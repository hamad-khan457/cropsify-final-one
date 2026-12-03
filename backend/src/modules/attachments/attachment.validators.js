const { body, param } = require('express-validator');

const KINDS = ['task_proof', 'expense_receipt', 'parcel_document', 'profile_photo', 'voice_message', 'support_photo',
  'salary_receipt', 'treatment_photo', 'payout_slip'];

// Multipart fields all arrive as strings, so these check the string form. The file
// itself is checked by multer (size) and attachment.storage (type, by its bytes).
const uploadValidator = [
  body('kind').trim().notEmpty().withMessage('kind is required')
    .isIn(KINDS).withMessage(`kind must be one of: ${KINDS.join(', ')}`),

  body('lat').optional({ checkFalsy: true })
    .isFloat({ min: -90, max: 90 }).withMessage('lat must be between -90 and 90'),

  body('lng').optional({ checkFalsy: true })
    .isFloat({ min: -180, max: 180 }).withMessage('lng must be between -180 and 180'),

  body('capturedAt').optional({ checkFalsy: true })
    .isISO8601().withMessage('capturedAt must be an ISO 8601 timestamp'),
];

// Without this a non-UUID reaches Postgres and returns 500 rather than a 422.
const attachmentIdValidator = [
  param('id').isUUID().withMessage('A valid attachment id is required'),
];

module.exports = { uploadValidator, attachmentIdValidator, KINDS };
