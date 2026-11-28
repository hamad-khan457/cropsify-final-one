const { Router } = require('express');
const controller = require('./moderation.controller');
const v = require('./moderation.validators');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');
const { validate } = require('../../middleware/validate.middleware');

// Mounted at /api/v1/admin/moderation. There is no delete: hiding is the
// strongest action, and it only sets hidden_at.
const router = Router();
router.use(authenticate, authorize('admin'));

router.get('/reports', v.queueValidator, validate, controller.queue);
router.post('/reports/:id/resolve', v.resolveValidator, validate, controller.resolve);
router.post('/reports/:id/appeal-decision', v.appealDecisionValidator, validate, controller.decideAppeal);

module.exports = router;
