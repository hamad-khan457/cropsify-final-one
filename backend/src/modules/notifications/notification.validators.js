const { body, param, query } = require('express-validator');

// An FCM registration token is ~150-200 characters of URL-safe text. The bounds
// keep junk out without guessing Google's exact format.
const tokenField = body('token').isString().trim().isLength({ min: 20, max: 4096 })
  .withMessage('A push token is required');

const registerDeviceValidator = [
  tokenField,
  body('platform').isIn(['android', 'ios']).withMessage('platform must be android or ios'),
];

const unregisterDeviceValidator = [tokenField];

const listNotificationsValidator = [
  query('limit').optional().isInt({ min: 1, max: 100 })
    .withMessage('limit must be between 1 and 100'),
  query('offset').optional().isInt({ min: 0 })
    .withMessage('offset must be 0 or more'),
  query('unreadOnly').optional().isBoolean()
    .withMessage('unreadOnly must be true or false'),
];

// Without this, a non-UUID id reaches Postgres and comes back as a 500 (invalid
// input syntax for type uuid) instead of a 422 the client can act on.
const notificationIdValidator = [
  param('id').isUUID().withMessage('A valid notification id is required'),
];

module.exports = {
  listNotificationsValidator, notificationIdValidator,
  registerDeviceValidator, unregisterDeviceValidator,
};
