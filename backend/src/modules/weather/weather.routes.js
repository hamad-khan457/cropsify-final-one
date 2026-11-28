const { Router } = require('express');
const controller = require('./weather.controller');
const v = require('./weather.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');

const router = Router();

router.use(authenticate);

// Read-only to clients. Nothing here writes weather — that is the poller's job,
// and an endpoint that let a client push readings would let a client invent them.
// Access is per parcel, decided by parcel.access.

// Alerts first, so 'alerts' is never read as a parcel id.
router.get('/alerts',                    v.listAlertsValidator, validate, controller.listAlerts);
router.post('/alerts/:id/acknowledge',   v.alertIdValidator,    validate, controller.acknowledgeAlert);

// Every parcel the caller can see, one line each — the screen's parcel switcher.
router.get('/parcels',                   controller.parcelSummaries);
router.get('/parcels/:id',               v.forParcelValidator,      validate, controller.forParcel);
router.get('/parcels/:id/spray-windows', v.sprayWindowsValidator,   validate, controller.sprayWindows);
router.get('/parcels/:id/history',       v.historyValidator,        validate, controller.history);
router.get('/parcels/:id/advisory',      v.parcelIdValidator,       validate, controller.advisory);
// M1 FE-9. The one write here, and it writes the season's calendar, not weather:
// the plan's watering becomes a calendar activity and a task. The amount and the
// date both come from the server's own plan; the client only picks which day.
router.get('/parcels/:id/irrigation',    v.parcelIdValidator,       validate, controller.irrigation);
router.post('/parcels/:id/irrigation/schedule',
                                         v.scheduleIrrigationValidator, validate,
                                         controller.scheduleIrrigation);

module.exports = router;
