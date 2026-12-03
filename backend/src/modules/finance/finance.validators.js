const { body, param, query } = require('express-validator');
const { MIN_DESCRIPTION_LENGTH } = require('./finance.service');

const CATEGORIES = ['fertiliser', 'pesticide', 'seed', 'labour', 'irrigation',
                    'machinery', 'transport', 'other'];
const STATUSES = ['pending', 'approved', 'rejected'];

const idValidator = (what) => [
  param('id').isUUID().withMessage(`A valid ${what} id is required`),
];

const submitExpenseValidator = [
  body('parcelId').isUUID().withMessage('A valid parcelId is required'),
  body('category').isIn(CATEGORIES)
    .withMessage(`category must be one of: ${CATEGORIES.join(', ')}`),
  body('amountPkr').isFloat({ gt: 0, max: 99999999 })
    .withMessage('amountPkr must be a positive amount'),
  // FR7.11. Checked again in the service so the rule survives a route change.
  body('description').trim().isLength({ min: MIN_DESCRIPTION_LENGTH, max: 2000 })
    .withMessage(`Describe what this was for, in at least ${MIN_DESCRIPTION_LENGTH} characters`),
  // CON-9: a claim without a receipt must not be creatable.
  body('receiptAttachmentId').isUUID()
    .withMessage('A receipt photo is required'),
  body('vendorId').optional({ nullable: true }).isUUID(),
  // M7 FE-5: was the vendor's delivery on time? Optional; kept only with a vendor.
  body('deliveredOnTime').optional({ nullable: true }).isBoolean().withMessage('deliveredOnTime is yes or no'),
  // The manager paid from their own pocket: approved, it is owed back to them.
  body('paidBySubmitter').optional({ nullable: true }).isBoolean().withMessage('paidBySubmitter is yes or no'),
  body('season').optional().trim().isLength({ max: 40 }),
  // No `submittedAt` here on purpose: the server stamps it (FR7.14). A client
  // that sends one is ignored rather than trusted.
];

const approveValidator = [
  ...idValidator('expense'),
  body('confirm').optional().isBoolean(),
  body('note').optional().trim().isLength({ max: 1000 }),
];

const rejectValidator = [
  ...idValidator('expense'),
  body('reason').trim().notEmpty().withMessage('Tell the manager why this was rejected')
    .isLength({ min: 3, max: 1000 }).withMessage('The reason must be at least 3 characters'),
];

const budgetValidator = [
  body('parcelId').isUUID().withMessage('A valid parcelId is required'),
  body('season').trim().notEmpty().withMessage('A season is required').isLength({ max: 40 }),
  body('amountPkr').isFloat({ gt: 0, max: 9999999999 })
    .withMessage('amountPkr must be a positive amount'),
  body('alertThresholdPct').optional().isInt({ min: 1, max: 100 })
    .withMessage('alertThresholdPct must be between 1 and 100'),
];

const updateBudgetValidator = [
  ...idValidator('budget'),
  body('amountPkr').optional().isFloat({ gt: 0, max: 9999999999 }),
  body('alertThresholdPct').optional().isInt({ min: 1, max: 100 }),
];

const vendorValidator = [
  body('name').trim().notEmpty().withMessage('A vendor name is required').isLength({ max: 150 }),
  body('phone').optional({ checkFalsy: true }).trim()
    .matches(/^03\d{9}$/).withMessage('Invalid Pakistani phone number'),
  body('paymentTerms').optional().trim().isLength({ max: 100 }),
  body('notes').optional().trim().isLength({ max: 1000 }),
];

const listValidator = [
  query('parcelId').optional().isUUID(),
  query('status').optional().isIn(STATUSES)
    .withMessage(`status must be one of: ${STATUSES.join(', ')}`),
  query('category').optional().isIn(CATEGORIES),
  query('submittedBy').optional().isUUID(),
  query('season').optional().trim().isLength({ min: 1, max: 40 }),
  query('from').optional().isISO8601(),
  query('to').optional().isISO8601(),
  query('limit').optional().isInt({ min: 1, max: 100 }),
  query('offset').optional().isInt({ min: 0 }),
];

/** FR7.5. Both built from the same rows, so they cannot disagree. */
const EXPORT_FORMATS = ['csv', 'pdf'];

const exportValidator = [
  ...listValidator,
  query('format').optional().isIn(EXPORT_FORMATS)
    .withMessage(`format must be one of: ${EXPORT_FORMATS.join(', ')}`),
];

const parcelQueryValidator = [
  query('parcelId').optional().isUUID().withMessage('A valid parcelId is required'),
];

const cropCyclesValidator = [
  query('parcelId').optional().isUUID().withMessage('parcelId must be a parcel id'),
];

const saleValidator = [
  param('id').isUUID().withMessage('A valid plan id is required'),
  body('quantity40kg').isFloat({ gt: 0, max: 10000000 })
    .withMessage('How many 40 kg units were sold (more than 0)'),
  body('pricePkrPer40kg').isFloat({ gt: 0, max: 1000000 })
    .withMessage('The price per 40 kg, in rupees (more than 0)'),
  body('buyer').optional({ values: 'null' }).isString().trim().isLength({ max: 150 }),
  body('soldOn').isISO8601({ strict: true }).withMessage('The sale date (YYYY-MM-DD)').bail()
    .customSanitizer((v) => String(v).slice(0, 10)),
];

module.exports = {
  cropCyclesValidator, saleValidator,
  submitExpenseValidator, approveValidator, rejectValidator,
  budgetValidator, updateBudgetValidator, vendorValidator,
  listValidator, exportValidator, parcelQueryValidator, idValidator,
  CATEGORIES, STATUSES,
};
