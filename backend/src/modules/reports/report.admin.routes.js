const { Router } = require('express');
const controller = require('./report.controller');
const v = require('./report.validators');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');
const { validate } = require('../../middleware/validate.middleware');

// Mounted at /api/v1/admin. Admin only (NFR-S4): these datasets span every account.
const router = Router();
router.use(['/export', '/report-schedules'], authenticate, authorize('admin'));

router.get('/export', v.exportValidator, validate, controller.exportData);
router.get('/report-schedules', controller.listSchedules);
router.post('/report-schedules', v.scheduleValidator, validate, controller.createSchedule);
router.post('/report-schedules/:id/disable', v.disableValidator, validate, controller.disableSchedule);

module.exports = router;
