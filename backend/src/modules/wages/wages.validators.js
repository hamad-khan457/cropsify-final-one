const { body, param, query } = require('express-validator');

const DATE = /^\d{4}-\d{2}-\d{2}$/;

const idParam = (name = 'id', what = 'wage request') => param(name).isUUID().withMessage(`A valid ${what} id is required`);

const previewValidator = [
  query('parcelId').isUUID().withMessage('Choose a parcel'),
  query('from').matches(DATE).withMessage('Choose the first day of the period'),
  query('to').matches(DATE).withMessage('Choose the last day of the period'),
];

// Shape only. Every amount is worked out again by the service; adjustmentPkr
// and payMethod are choices, not amounts.
const createValidator = [
  body('parcelId').isUUID().withMessage('Choose a parcel'),
  body('from').matches(DATE).withMessage('Choose the first day of the period'),
  body('to').matches(DATE).withMessage('Choose the last day of the period'),
  body('note').optional({ nullable: true }).isString().isLength({ max: 500 }),
  body('lines').isArray({ min: 1, max: 200 }).withMessage('Choose at least one worker to pay'),
  body('lines.*.workerId').isUUID().withMessage('A valid worker id is required'),
  // Wages are paid through Cropsify only, so every rupee is on record for the
  // manager and the landowner. Cash lines from before still close (cash-paid).
  body('lines.*.payMethod').optional().isIn(['cropsify']).withMessage('Wages are paid through Cropsify only'),
  body('lines.*.adjustmentPkr').optional({ nullable: true }).isFloat({ min: -10000000, max: 10000000 })
    .withMessage('A bonus or deduction must be a number'),
  body('lines.*.adjustmentReason').optional({ nullable: true }).isString().isLength({ max: 300 }),
];

const workerIdValidator = [idParam('workerId', 'worker')];

// "Pay" / "Pay & remove" one worker: only the choice, never an amount.
const payWorkerValidator = [
  idParam('workerId', 'worker'),
  body('method').optional().isIn(['cropsify']).withMessage('Wages are paid through Cropsify only'),
  body('settle').optional().isBoolean().withMessage('settle is true or false'),
];

const listValidator = [
  query('parcelId').optional().isUUID(),
  query('status').optional().isIn(['submitted', 'approved', 'rejected', 'withdrawn']),
];

const requestIdValidator = [idParam()];

const rejectValidator = [
  idParam(),
  body('reason').isString().trim().isLength({ min: 3, max: 500 }).withMessage('Say why — the manager reads it'),
];

const lineIdValidator = [idParam('id', 'wage')];

const notReceivedValidator = [
  idParam('id', 'wage'),
  body('note').optional({ nullable: true }).isString().trim().isLength({ max: 500 }),
];

const adminListValidator = [
  query('view').optional().isIn(['attention', 'in_progress', 'completed', 'cash', 'awaiting', 'all']).withMessage('Unknown view'),
  query('search').optional().isString().trim().isLength({ max: 80 }),
  query('page').optional().isInt({ min: 1 }),
  query('limit').optional().isInt({ min: 1, max: 100 }),
];

const adminNoteValidator = [
  idParam('id', 'wage payout'),
  body('note').optional({ nullable: true }).isString().trim().isLength({ max: 500 }),
];

const adminManualValidator = [
  idParam('id', 'wage payout'),
  body('reference').isString().trim().isLength({ min: 4, max: 80 })
    .withMessage('Enter the transaction ID from the wallet or bank you paid from'),
  body('note').optional({ nullable: true }).isString().trim().isLength({ max: 500 }),
  body('slipAttachmentId').optional({ nullable: true }).isUUID().withMessage('Upload the slip again'),
];

const adminResolveValidator = [
  idParam('id', 'wage payout'),
  body('note').isString().trim().isLength({ min: 3, max: 500 })
    .withMessage('Say how this was resolved — the worker and landowner see it'),
];

module.exports = {
  previewValidator, createValidator, workerIdValidator, payWorkerValidator, listValidator, requestIdValidator, rejectValidator,
  lineIdValidator, notReceivedValidator,
  adminListValidator, adminNoteValidator, adminManualValidator, adminResolveValidator,
};
