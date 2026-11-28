const { body, param, query } = require('express-validator');

const DATASETS = ['users', 'finance', 'tasks', 'kpis'];

const exportValidator = [
  query('dataset').isIn(DATASETS).withMessage('Choose users, finance, tasks or kpis'),
  query('format').optional().isIn(['csv', 'pdf']).withMessage('Choose csv or pdf'),
  query('from').optional().isISO8601({ strict: true }).matches(/^\d{4}-\d{2}-\d{2}$/)
    .withMessage('from must be a date (YYYY-MM-DD)'),
  query('to').optional().isISO8601({ strict: true }).matches(/^\d{4}-\d{2}-\d{2}$/)
    .withMessage('to must be a date (YYYY-MM-DD)'),
];

const scheduleValidator = [
  body('dataset').isIn(DATASETS).withMessage('Choose users, finance, tasks or kpis'),
  body('format').optional().isIn(['csv', 'pdf']).withMessage('Choose csv or pdf'),
  body('frequency').isIn(['weekly', 'monthly']).withMessage('Choose weekly or monthly'),
  body('recipients').isArray({ min: 1, max: 10 }).withMessage('Add 1 to 10 email addresses'),
  body('recipients.*').trim().isEmail().withMessage('Each recipient must be an email address'),
  body('reason').optional({ values: 'falsy' }).trim().isLength({ max: 500 }),
];

const disableValidator = [
  param('id').isUUID().withMessage('id must be a UUID'),
  body('reason').trim().isLength({ min: 5, max: 500 })
    .withMessage('Say why, in at least 5 characters — it goes to the audit log'),
];

module.exports = { exportValidator, scheduleValidator, disableValidator };
