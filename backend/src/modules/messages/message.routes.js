const { Router } = require('express');
const controller = require('./message.controller');
const v = require('./message.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');

const router = Router();

router.use(authenticate);

// No role guards. Both sides of a conversation reach the same routes, and which
// side the caller is on is decided from the thread itself — a role check would
// answer the wrong question.

router.get('/unread-count',                                             controller.unreadCount);
router.get('/threads',                                                  controller.listThreads);
router.post('/threads',            v.openThreadValidator,    validate,  controller.openThread);
router.get('/threads/:id',         v.listMessagesValidator,  validate,  controller.getMessages);
router.post('/threads/:id',        v.sendMessageValidator,   validate,  controller.sendMessage);
router.post('/threads/:id/read',   v.threadIdValidator,      validate,  controller.markRead);

module.exports = router;
