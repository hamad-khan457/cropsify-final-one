const { body, param, query } = require('express-validator');

const parcelIdValidator = [
  param('id').isUUID().withMessage('A valid parcel id is required'),
];

const alertIdValidator = [
  param('id').isUUID().withMessage('A valid alert id is required'),
];

const forParcelValidator = [
  ...parcelIdValidator,
  query('days').optional().isInt({ min: 1, max: 14 })
    .withMessage('days must be between 1 and 14'),
];

const sprayWindowsValidator = [
  ...parcelIdValidator,
  query('days').optional().isInt({ min: 1, max: 7 })
    .withMessage('days must be between 1 and 7'),
];

const historyValidator = [
  ...parcelIdValidator,
  query('from').optional().isISO8601().withMessage('from must be a date'),
  query('to').optional().isISO8601().withMessage('to must be a date')
    .custom((to, { req }) => !req.query.from || String(req.query.from).slice(0, 10) <= String(to).slice(0, 10))
    .withMessage('to must be on or after from'),
];

const listAlertsValidator = [
  query('parcelId').optional().isUUID().withMessage('A valid parcelId is required'),
  query('includeAcknowledged').optional().isBoolean(),
];

const scheduleIrrigationValidator = [
  ...parcelIdValidator,
  body('date').optional({ nullable: true }).isISO8601({ strict: true })
    .withMessage('date must be a day from the irrigation plan (YYYY-MM-DD)')
    .customSanitizer((d) => String(d).slice(0, 10)),
];

module.exports = {
  parcelIdValidator, alertIdValidator, forParcelValidator,
  sprayWindowsValidator, historyValidator, listAlertsValidator, scheduleIrrigationValidator,
};
