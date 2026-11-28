const { Router } = require('express');
const rateLimit = require('express-rate-limit');
const controller = require('./assistant.controller');
const v = require('./assistant.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');

const router = Router();

// Every role may ask: what each one is told is decided per route in the service
// (workers get no finance or market figures).
router.use(authenticate, authorize('landowner', 'manager', 'worker'));

// Each question can cost a language-model call, so questions are limited per user,
// not per address (workers behind one carrier address would share an IP limit).
// The daily allowance is counted in the database by the service.
const askLimiter = rateLimit({
  windowMs: 60 * 1000,
  max: parseInt(process.env.ASSISTANT_RATE_PER_MINUTE || '12', 10),
  keyGenerator: (req) => `assistant:${req.user.sub}`,
  standardHeaders: true,
  legacyHeaders: false,
  message: { success: false, message: 'You are asking too quickly. Please wait a moment.' },
});

router.post('/sessions',                v.createSessionValidator, validate, controller.createSession);
router.get('/sessions',                 controller.listSessions);
router.get('/sessions/:id/messages',    v.listMessagesValidator,  validate, controller.listMessages);
router.post('/sessions/:id/messages',   askLimiter, v.sendMessageValidator, validate, controller.sendMessage);
router.delete('/sessions/:id',          v.sessionId,              validate, controller.archiveSession);

module.exports = router;
