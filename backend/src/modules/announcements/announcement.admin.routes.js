const { Router } = require('express');
const controller = require('./announcement.controller');
const v = require('./announcement.validators');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');
const { validate } = require('../../middleware/validate.middleware');

// Mounted at /api/v1/admin/announcements. Nothing deletes one: ending it early
// sets ends_at, so the list stays a record of what users were told.
const router = Router();
router.use(authenticate, authorize('admin'));

router.get('/', controller.list);
router.post('/', v.publishValidator, validate, controller.publish);
router.post('/:id/end', v.endValidator, validate, controller.end);

module.exports = router;
