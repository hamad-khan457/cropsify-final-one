const { Router } = require('express');
const controller = require('./moderation.controller');
const v = require('./moderation.validators');
const { authenticate } = require('../../middleware/auth.middleware');
const { validate } = require('../../middleware/validate.middleware');

// Mounted at /api/v1/moderation: the app's side — report, see decisions, appeal.
const router = Router();
router.use(authenticate);

router.post('/reports', v.reportValidator, validate, controller.report);
router.get('/mine', controller.mine);
router.post('/reports/:id/appeal', v.appealValidator, validate, controller.appeal);

module.exports = router;
