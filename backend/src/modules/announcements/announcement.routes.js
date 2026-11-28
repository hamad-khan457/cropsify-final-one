const { Router } = require('express');
const controller = require('./announcement.controller');
const v = require('./announcement.validators');
const { authenticate } = require('../../middleware/auth.middleware');
const { validate } = require('../../middleware/validate.middleware');

// Mounted at /api/v1/announcements: the app's banner.
const router = Router();
router.use(authenticate);

router.get('/active', controller.active);
router.post('/:id/dismiss', v.idValidator, validate, controller.dismiss);

module.exports = router;
