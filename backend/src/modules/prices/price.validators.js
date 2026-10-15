const { param, query } = require('express-validator');

// The agro service's Province enum.
const PROVINCES = [
  'Punjab', 'Sindh', 'Khyber Pakhtunkhwa', 'Balochistan',
  'Gilgit-Baltistan', 'Azad Jammu & Kashmir', 'Islamabad Capital Territory',
];

const province = query('province').optional().isIn(PROVINCES)
  .withMessage(`province must be one of: ${PROVINCES.join(', ')}`);

const cropId = param('cropId').matches(/^[a-z][a-z0-9_]{0,63}$/)
  .withMessage('A valid crop id is required');

const boardValidator = [province];

const historyValidator = [
  cropId,
  province,
  query('days').optional().isInt({ min: 1, max: 730 }).withMessage('days must be between 1 and 730'),
];

const marketsValidator = [
  cropId,
  query('on').optional().isISO8601({ strict: true }).withMessage('on must be a date (YYYY-MM-DD)'),
];

module.exports = { boardValidator, historyValidator, marketsValidator, PROVINCES };
