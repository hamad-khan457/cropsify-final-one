const { Router } = require('express');
const controller = require('./satellite.controller');
const v = require('./satellite.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');

const router = Router();

router.use(authenticate);

// Read-only. Imagery is pulled by the scheduled agent and nothing else: CON-8
// says the satellite agent exposes no user controls, and a "refresh now" button
// would let one impatient user spend the whole project's Earth Engine quota.
// Access is per parcel, decided by parcel.access.

router.get('/zones/:id',            v.zoneIdValidator,  validate, controller.getZone);
router.get('/parcels/:id',          v.healthValidator,  validate, controller.parcelHealth);
router.get('/parcels/:id/history',  v.historyValidator, validate, controller.history);

module.exports = router;
