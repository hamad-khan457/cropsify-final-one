const { body, param, query } = require('express-validator');

const transferIdValidator = [
  param('id').isUUID().withMessage('A valid payment id is required'),
];

const checkoutValidator = [
  param('id').isUUID().withMessage('A valid assignment id is required'),
  body('kind').optional().isIn(['payment', 'settlement']).withMessage('kind must be payment or settlement'),
];

// Shape only; the service checks the number properly (mobile format, IBAN checksum).
const accountValidator = [
  body('method').isIn(['easypaisa', 'jazzcash', 'raast', 'bank'])
    .withMessage('Choose Easypaisa, JazzCash, Raast ID or a bank account'),
  body('accountTitle').isString().trim().isLength({ min: 3, max: 100 })
    .withMessage('Enter the name the account is registered in'),
  body('accountNumber').isString().trim().isLength({ min: 10, max: 40 })
    .withMessage('Enter the account number'),
  body('bankName').optional({ nullable: true }).isString().trim().isLength({ max: 80 }),
  body('password').optional({ nullable: true }).isString().isLength({ max: 200 }),
];

const verifyAccountValidator = [
  body('requestId').isUUID().withMessage('Ask for a new code'),
  body('code').isString().trim().matches(/^\d{6}$/).withMessage('Enter the 6-digit code from the SMS'),
];

const notReceivedValidator = [
  ...transferIdValidator,
  body('note').optional({ nullable: true }).isString().trim().isLength({ max: 500 }),
];

const adminListValidator = [
  query('view').optional().isIn(['attention', 'in_progress', 'completed', 'awaiting', 'failed', 'all'])
    .withMessage('Unknown view'),
  query('search').optional().isString().trim().isLength({ max: 80 }),
  query('page').optional().isInt({ min: 1 }),
  query('limit').optional().isInt({ min: 1, max: 100 }),
];

const adminRetryValidator = [
  ...transferIdValidator,
  body('note').optional({ nullable: true }).isString().trim().isLength({ max: 500 }),
];

const adminManualValidator = [
  ...transferIdValidator,
  body('reference').isString().trim().isLength({ min: 4, max: 80 })
    .withMessage('Enter the transaction ID from the wallet or bank you paid from'),
  body('note').optional({ nullable: true }).isString().trim().isLength({ max: 500 }),
  body('slipAttachmentId').optional({ nullable: true }).isUUID().withMessage('Upload the slip again'),
];

const adminResolveValidator = [
  ...transferIdValidator,
  body('note').isString().trim().isLength({ min: 3, max: 500 })
    .withMessage('Say how this was resolved — the manager and landowner see it'),
];

const adminEmailValidator = [
  ...transferIdValidator,
  body('to').optional().isIn(['manager', 'landowner']).withMessage('Send it to the manager or the landowner'),
  body('message').isString().trim().isLength({ min: 10, max: 2000 })
    .withMessage('Write the message to send (10 to 2000 characters)'),
];

module.exports = {
  transferIdValidator, checkoutValidator, accountValidator, verifyAccountValidator, notReceivedValidator,
  adminListValidator, adminRetryValidator, adminManualValidator, adminResolveValidator, adminEmailValidator,
};
