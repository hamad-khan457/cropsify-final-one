const { Router } = require('express');
const controller = require('./notification.controller');
const {
  listNotificationsValidator, notificationIdValidator,
  registerDeviceValidator, unregisterDeviceValidator,
} = require('./notification.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');

const router = Router();

// Every notification belongs to exactly one user, and every route below is scoped
// to req.user.sub — there is no role gate because there is nothing role-specific
// here: a worker reads their notifications the same way a landowner does.
router.use(authenticate);

router.get('/',                 listNotificationsValidator, validate, controller.list);
router.get('/unread-count',                                           controller.unreadCount);
router.post('/read-all',                                              controller.markAllRead);
// The phone this session runs on, for push. DELETE carries the token in the body
// rather than the path: it is the device's credential and should not sit in logs.
router.post('/devices',         registerDeviceValidator,    validate, controller.registerDevice);
router.delete('/devices',       unregisterDeviceValidator,  validate, controller.unregisterDevice);
router.patch('/:id/read',       notificationIdValidator,    validate, controller.markRead);

module.exports = router;
