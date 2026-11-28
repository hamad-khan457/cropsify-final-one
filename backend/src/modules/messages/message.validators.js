const { body, param, query } = require('express-validator');

const threadIdValidator = [
  param('id').isUUID().withMessage('A valid conversation id is required'),
];

const openThreadValidator = [
  body('parcelId').isUUID().withMessage('A valid parcelId is required'),
  // The other person. Optional because a manager opening the landowner thread is
  // implicit; the service says when it is needed. `managerId` is the older name.
  body('userId').optional().isUUID().withMessage('A valid userId is required'),
  body('managerId').optional().isUUID().withMessage('A valid managerId is required'),
];

const sendMessageValidator = [
  ...threadIdValidator,
  body('kind').optional().isIn(['text', 'voice']).withMessage('kind must be text or voice'),
  // Text needs a body; voice needs a recording and its length — both checked in
  // the service, which knows the kind.
  body('body').optional({ nullable: true }).isString().trim()
    .isLength({ max: 4000 }).withMessage('That message is too long'),
  body('attachmentId').optional().isUUID().withMessage('A valid attachmentId is required'),
  body('durationMs').optional().isInt({ min: 1, max: 5 * 60 * 1000 })
    .withMessage('A voice message can be up to 5 minutes long'),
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
