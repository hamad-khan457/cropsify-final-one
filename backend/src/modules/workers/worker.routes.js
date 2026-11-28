const { Router } = require('express');
const controller = require('./worker.controller');
const v = require('./worker.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');
const { idempotent } = require('../../middleware/idempotency.middleware');

const router = Router();

router.use(authenticate);

// ── The worker's own surface.
//    Declared before '/:id' so "attendance" is never read as a worker id, and
//    role-gated because only a worker checks themselves in. Everything else is
//    gated per parcel by parcel.access, not by role.
router.post('/attendance/check-in',  authorize('worker'), idempotent, v.checkInValidator, validate,
                                                                     controller.checkIn);
router.post('/attendance/check-out', authorize('worker'), idempotent, v.checkOutValidator, validate,
            controller.checkOut);

// A worker's own profile — the area and skills managers find them by.
router.get('/me/profile', authorize('worker'),                               controller.myProfile);
router.put('/me/profile', authorize('worker'), v.profileValidator, validate, controller.updateMyProfile);

// ── Hiring: workers in the manager's region, or anyone matching a search ────
router.get('/directory',  authorize('manager'), v.directoryValidator, validate, controller.directory);

// ── The manager's daily board and corrections ───────────────────────────────
router.get('/attendance',            v.listValidator,     validate, controller.attendanceForDate);
router.patch('/attendance/:id',      v.overrideValidator, validate, controller.overrideAttendance);

// ── Workers ─────────────────────────────────────────────────────────────────
router.get('/',                      v.listValidator,           validate, controller.list);
router.post('/',                     v.registerWorkerValidator, validate, controller.register);
router.patch('/:id',                 v.updateWorkerValidator,   validate, controller.update);
router.delete('/:id',                v.workerIdValidator,       validate, controller.remove);

router.get('/:id/attendance',        v.monthValidator,    validate, controller.attendanceForMonth);
router.post('/:id/attendance',       v.recordValidator,   validate, controller.recordAttendance);
router.get('/:id/wages',             v.monthValidator,    validate, controller.wages);
router.get('/:id/performance',       v.performanceValidator, validate, controller.performance);
router.get('/:id/ratings',           v.workerIdValidator, validate, controller.listRatings);
router.post('/:id/ratings',          v.rateValidator,     validate, controller.rate);

module.exports = router;
