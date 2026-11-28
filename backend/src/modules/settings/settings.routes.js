const { Router } = require('express');
const controller = require('./settings.controller');
const { authenticate } = require('../../middleware/auth.middleware');

// Mounted at /api/v1/settings: the few values the app itself acts on.
const router = Router();
router.use(authenticate);

router.get('/client', controller.clientSettings);

module.exports = router;
