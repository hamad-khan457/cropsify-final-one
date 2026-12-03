const { body, param, query } = require('express-validator');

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

  // The task this scan answers — a satellite investigation's "scan this zone".
  body('taskId').optional().isUUID().withMessage('taskId must be a valid task id'),

  // The phone's crop-conditioning warning (ScanResultModel.openTopCrop): the
  // disease agent raises nothing on its own off a result that may be wrong.
  body('cropMismatch').optional().isBoolean().withMessage('cropMismatch must be true or false')
    .toBoolean(),
];

const METHODS = ['cultural', 'biological', 'chemical'];

const scanIdValidator = [
  param('id').isUUID().withMessage('A valid scan id is required'),
];

const parcelFilterValidator = [
  query('parcelId').optional().isUUID().withMessage('parcelId must be a valid UUID'),
];

const treatmentValidator = [
  ...scanIdValidator,
  body('method').isIn(METHODS).withMessage(`method must be one of: ${METHODS.join(', ')}`),
  // Without the product a chemical treatment cannot be checked against the label
  // or the PHI later, which is the point of recording it.
  body('product')
    .if(body('method').equals('chemical'))
    .trim().notEmpty().withMessage('Say which product was sprayed'),
  body('product').optional({ nullable: true }).trim()
    .isLength({ max: 150 }).withMessage('Product must be under 150 characters'),
  body('doseText').optional({ nullable: true }).trim()
    .isLength({ max: 150 }).withMessage('Dose must be under 150 characters'),
  body('notes').optional({ nullable: true }).trim()
    .isLength({ max: 2000 }).withMessage('Notes must be under 2000 characters'),
  body('taskId').optional({ nullable: true }).isUUID().withMessage('taskId must be a valid task id'),
];

const followUpValidator = [
  param('id').isUUID().withMessage('A valid treatment id is required'),
  body('effectiveness').isInt({ min: 1, max: 5 })
    .withMessage('Rate how well it worked from 1 (no effect) to 5 (cleared up)'),
  body('followUpScanId').optional({ nullable: true }).isUUID()
    .withMessage('followUpScanId must be a valid scan id'),
  body('photoId').optional({ nullable: true }).isUUID()
    .withMessage('photoId must be a valid attachment id'),
  body('notes').optional({ nullable: true }).trim()
    .isLength({ max: 2000 }).withMessage('Notes must be under 2000 characters'),
];

module.exports = {
  submitScanValidator, scanIdValidator, parcelFilterValidator, treatmentValidator, followUpValidator,
  METHODS,
};
