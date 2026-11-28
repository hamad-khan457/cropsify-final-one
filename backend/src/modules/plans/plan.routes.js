const { Router } = require('express');
const controller = require('./plan.controller');
const v = require('./plan.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');

const router = Router();

router.use(authenticate);

// No role guards. A plan is reachable by whoever can reach its parcel, and
// closing a season needs 'owner' — both decided in the service by parcel.access.
// There is no create route: a plan comes from accepting a recommendation, which
// is the only way it can be traced back to the figures that justified it.

// Declared before '/:id' so neither is read as a plan id.
router.get('/calendar',              v.calendarValidator,   validate, controller.calendar);

router.patch('/activities/:id',      v.rescheduleValidator, validate, controller.rescheduleActivity);
router.patch('/activities/:id/status',
                                     v.activityStatusValidator, validate, controller.setActivityStatus);
router.post('/activities/:id/task',  v.createTaskValidator, validate, controller.createTask);

router.get('/',                      v.listPlansValidator,  validate, controller.list);
router.get('/:id',                   v.planIdValidator,     validate, controller.getOne);
router.post('/:id/complete',         v.planIdValidator,     validate, controller.complete);
router.post('/:id/abandon',          v.planIdValidator,     validate, controller.abandon);
// Before sowing only: ends the plan so another crop can be chosen.
router.post('/:id/replan',           v.planIdValidator,     validate, controller.replan);

module.exports = router;
