const { body, param, query } = require('express-validator');

const sessionId = param('id').isUUID().withMessage('A valid conversation id is required');

const createSessionValidator = [
  body('parcelId').optional({ values: 'null' }).isUUID().withMessage('parcelId must be a parcel id'),
  body('cropId').optional({ values: 'null' }).matches(/^[a-z][a-z0-9_]{0,63}$/)
    .withMessage('cropId must be a crop id such as wheat'),
  body('title').optional({ values: 'null' }).isString().trim().isLength({ max: 80 })
    .withMessage('title is at most 80 characters'),
];

const listMessagesValidator = [
  sessionId,
  query('limit').optional().isInt({ min: 1, max: 100 }).toInt().withMessage('limit must be 1-100'),
  query('before').optional().isISO8601().withMessage('before must be a time'),
];

const sendMessageValidator = [
  sessionId,
  body('text').isString().withMessage('Type a question').bail()
    .trim().isLength({ min: 1, max: 1000 }).withMessage('A question is 1 to 1000 characters'),
  body('scanId').optional({ values: 'null' }).isUUID().withMessage('scanId must be a scan id'),
];

module.exports = { sessionId: [sessionId], createSessionValidator, listMessagesValidator, sendMessageValidator };
