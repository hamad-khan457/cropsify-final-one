const { body, param, query } = require('express-validator');

const threadIdValidator = [
  param('id').isUUID().withMessage('A valid conversation id is required'),
];

const openThreadValidator = [
  body('parcelId').isUUID().withMessage('A valid parcelId is required'),
  // Optional because a manager opening a thread is implicitly the manager side;
  // the service requires it when the caller is the landowner.
  body('managerId').optional().isUUID().withMessage('A valid managerId is required'),
];

const sendMessageValidator = [
  ...threadIdValidator,
  body('body').trim().notEmpty().withMessage('Write something before sending')
    .isLength({ max: 4000 }).withMessage('That message is too long'),
];

const listMessagesValidator = [
  ...threadIdValidator,
  query('limit').optional().isInt({ min: 1, max: 100 }),
  // Cursor rather than offset: a conversation grows while it is being read, and
  // an offset would skip or repeat lines as new messages arrive.
  query('before').optional().isISO8601().withMessage('before must be an ISO 8601 timestamp'),
];

module.exports = {
  threadIdValidator, openThreadValidator, sendMessageValidator, listMessagesValidator,
};
