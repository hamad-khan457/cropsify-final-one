const { body, param, query } = require('express-validator');

const PERMISSION_LEVELS = ['view_only', 'standard', 'full'];

const searchValidator = [
  query('q').optional().trim().isLength({ max: 100 }),
  query('location').optional().trim().isLength({ max: 200 }),
  query('crop').optional().trim().isLength({ max: 100 }),
  query('minRating').optional().isFloat({ min: 1, max: 5 })
    .withMessage('minRating must be between 1 and 5'),
  query('limit').optional().isInt({ min: 1, max: 50 }),
  query('offset').optional().isInt({ min: 0 }),
];

const managerIdValidator = [
  param('id').isUUID().withMessage('A valid manager id is required'),
];

const assignmentIdValidator = [
  param('id').isUUID().withMessage('A valid assignment id is required'),
];

// Shared by assign and invite: the same three limits are set in both places.
const permissionFields = [
  body('permissionLevel').optional()
    .isIn(PERMISSION_LEVELS).withMessage(`permissionLevel must be one of: ${PERMISSION_LEVELS.join(', ')}`),
  body('maxExpenseAmount').optional({ nullable: true })
    .isFloat({ min: 0, max: 99999999 }).withMessage('maxExpenseAmount must be a positive amount'),
  body('canCreateTasks').optional().isBoolean().withMessage('canCreateTasks must be true or false'),
];

// The parcel's budget, set while handing the parcel over. Optional here so older
// app builds that do not send it keep working; the current app always does.
const budgetField = body('budgetPkr').optional({ nullable: true })
  .isFloat({ gt: 0, max: 99999999 }).withMessage('Enter the parcel budget in rupees');

// The monthly salary a landowner states; omitted, the admin scale decides.
const salaryField = body('monthlySalaryPkr').optional({ nullable: true })
  .isFloat({ min: 0, max: 99999999 }).withMessage('Enter the monthly salary in rupees');

const PAYMENT_METHODS = ['cash', 'bank', 'mobile_wallet', 'other'];

const setSalaryValidator = [
  param('id').isUUID().withMessage('A valid assignment id is required'),
  body('followScale').optional().isBoolean().toBoolean(),
  body('monthlySalaryPkr')
    .if((value, { req }) => !req.body.followScale)
    .isFloat({ min: 0, max: 99999999 }).withMessage('Enter the monthly salary in rupees'),
  body('reason')
    .if((value, { req }) => !req.body.followScale)
    .trim().isLength({ min: 3, max: 500 }).withMessage('Say why the salary is changing'),
];

const declineSalaryValidator = [
  param('id').isUUID().withMessage('A valid assignment id is required'),
  body('note').optional({ nullable: true }).trim().isLength({ max: 500 })
    .withMessage('Keep the note under 500 characters'),
];

const paymentFields = [
  body('paidOn').optional({ nullable: true }).isISO8601({ strict: true })
    .withMessage('paidOn must be a date (YYYY-MM-DD)'),
  body('method').optional().isIn(PAYMENT_METHODS)
    .withMessage(`method must be one of: ${PAYMENT_METHODS.join(', ')}`),
  body('note').optional({ nullable: true }).trim().isLength({ max: 500 }),
  body('receiptAttachmentId').optional({ nullable: true }).isUUID()
    .withMessage('A valid receipt attachment id is required'),
];

const paymentValidator = [
  param('id').isUUID().withMessage('A valid assignment id is required'),
  body('amountPkr').isFloat({ gt: 0, max: 99999999 }).withMessage('Enter the amount paid in rupees'),
  body('method').isIn(PAYMENT_METHODS).withMessage(`method must be one of: ${PAYMENT_METHODS.join(', ')}`),
  ...paymentFields,
];

const settleValidator = [
  param('id').isUUID().withMessage('A valid assignment id is required'),
  ...paymentFields,
];

const voidPaymentValidator = [
  param('id').isUUID().withMessage('A valid assignment id is required'),
  param('paymentId').isUUID().withMessage('A valid payment id is required'),
  body('reason').trim().isLength({ min: 3, max: 500 }).withMessage('Say why this payment is being voided'),
];

const suggestionValidator = [
  query('parcelId').isUUID().withMessage('A valid parcelId is required'),
];

const assignValidator = [
  body('parcelId').isUUID().withMessage('A valid parcelId is required'),
  body('managerId').isUUID().withMessage('A valid managerId is required'),
  ...permissionFields,
  budgetField,
  salaryField,
  body('replace').optional().isBoolean().withMessage('replace must be true or false').toBoolean(),
];

const updateAssignmentValidator = [...assignmentIdValidator, ...permissionFields];

const inviteValidator = [
  body('parcelId').isUUID().withMessage('A valid parcelId is required'),
  body('email').optional({ checkFalsy: true }).trim().isEmail()
    .withMessage('A valid email address is required').normalizeEmail(),
  body('phone').optional({ checkFalsy: true }).trim()
    .matches(/^03\d{9}$/).withMessage('Invalid Pakistani phone number'),
  ...permissionFields,
  budgetField,
  salaryField,
];

const acceptInviteValidator = [
  body('token').trim().notEmpty().withMessage('An invitation token is required')
    // The token is 32 random bytes as hex. Checking the shape here keeps junk out
    // of the hash lookup entirely.
    .isLength({ min: 64, max: 64 }).withMessage('That invitation link is not valid')
    .isHexadecimal().withMessage('That invitation link is not valid'),
];

const profileValidator = [
  body('location').optional().trim().isLength({ max: 200 }),
  body('yearsExperience').optional().isInt({ min: 0, max: 80 })
    .withMessage('yearsExperience must be between 0 and 80'),
  body('specializations').optional().isArray({ max: 20 })
    .withMessage('specializations must be a list of up to 20 crops'),
  body('specializations.*').optional().trim().isLength({ min: 1, max: 60 }),
  body('bio').optional().trim().isLength({ max: 1000 }),
  body('isAvailable').optional().isBoolean(),
];

const rateValidator = [
  ...managerIdValidator,
  body('parcelId').isUUID().withMessage('A valid parcelId is required'),
  body('stars').isInt({ min: 1, max: 5 }).withMessage('stars must be between 1 and 5'),
  body('month').optional().isISO8601().withMessage('month must be a date'),
  body('note').optional().trim().isLength({ max: 1000 }),
];

const parcelQueryValidator = [
  query('parcelId').isUUID().withMessage('A valid parcelId is required'),
];

const optionalParcelQueryValidator = [
  query('parcelId').optional().isUUID().withMessage('A valid parcelId is required'),
];

module.exports = {
  searchValidator, managerIdValidator, assignmentIdValidator,
  assignValidator, updateAssignmentValidator,
  inviteValidator, acceptInviteValidator,
  profileValidator, rateValidator,
  parcelQueryValidator, optionalParcelQueryValidator,
  setSalaryValidator, declineSalaryValidator, paymentValidator, settleValidator, voidPaymentValidator, suggestionValidator,
  PERMISSION_LEVELS, PAYMENT_METHODS,
};
