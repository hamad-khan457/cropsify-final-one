const { param, query } = require('express-validator');

const parcelIdValidator = [
  param('id').isUUID().withMessage('A valid parcel id is required'),
];

const healthValidator = [
  ...parcelIdValidator,
  query('pixels').optional().isBoolean().withMessage('pixels must be true or false'),
];

const historyValidator = [
  ...parcelIdValidator,
  query('limit').optional().isInt({ min: 1, max: 104 })
    .withMessage('limit must be between 1 and 104'),
];

const zoneIdValidator = [
  param('id').isUUID().withMessage('A valid zone id is required'),
];

module.exports = { healthValidator, historyValidator, zoneIdValidator };
