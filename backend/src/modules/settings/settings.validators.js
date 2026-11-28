const { body, param, query } = require('express-validator');

const updateValidator = [
  param('key').matches(/^[a-z0-9_]{1,60}$/).withMessage('Unknown setting'),
  // The type is checked against the setting's definition in the service; here
  // it only has to be present.
  body('value').exists().withMessage('Give the new value'),
  body('reason').trim().isLength({ min: 5, max: 500 })
    .withMessage('Say why, in at least 5 characters — it goes to the audit log'),
];

const historyValidator = [
  query('key').optional().matches(/^[a-z0-9_]{1,60}$/).withMessage('Unknown setting'),
];

module.exports = { updateValidator, historyValidator };
