const { query } = require('express-validator');

const point = [
  query('lat').optional().isFloat({ min: -90, max: 90 }).withMessage('lat must be a latitude').toFloat(),
  query('lon').optional().isFloat({ min: -180, max: 180 }).withMessage('lon must be a longitude').toFloat(),
];

const searchValidator = [
  query('q').trim().isLength({ min: 1, max: 100 }).withMessage('Type a place to search for'),
  ...point,
  query('limit').optional().isInt({ min: 1, max: 10 }).toInt(),
];

const reverseValidator = [
  query('lat').isFloat({ min: -90, max: 90 }).withMessage('lat must be a latitude').toFloat(),
  query('lon').isFloat({ min: -180, max: 180 }).withMessage('lon must be a longitude').toFloat(),
];

module.exports = { searchValidator, reverseValidator };
