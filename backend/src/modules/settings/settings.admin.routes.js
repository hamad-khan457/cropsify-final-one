const { Router } = require('express');
const controller = require('./settings.controller');
const v = require('./settings.validators');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');
const { validate } = require('../../middleware/validate.middleware');

// Mounted at /api/v1/admin/settings. There is no route that takes an API key:
// secrets live only in .env, and /integrations reports configured-or-missing.
const router = Router();
router.use(authenticate, authorize('admin'));

router.get('/', controller.list);
router.get('/history', v.historyValidator, validate, controller.history);
router.get('/integrations', controller.integrations);
router.put('/:key', v.updateValidator, validate, controller.update);

module.exports = router;
