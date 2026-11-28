const express  = require('express');
const {
  predict, history, getOne, recordTreatment, addFollowUp, insights, prevention,
} = require('./scan.controller');
const {
  submitScanValidator, scanIdValidator, parcelFilterValidator, treatmentValidator, followUpValidator,
} = require('./scan.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');

const router = express.Router();

// POST /api/v1/scan/predict — inference runs on-device; this persists the result.
router.post('/predict', authenticate, submitScanValidator, validate, predict);

// GET /api/v1/scan/history[?parcelId=] — own scans, or a parcel's, with treatments.
router.get('/history', authenticate, parcelFilterValidator, validate, history);

// GET /api/v1/scan/insights[?parcelId=] — recurrence by disease × parcel × season.
router.get('/insights', authenticate, parcelFilterValidator, validate, insights);

// GET /api/v1/scan/prevention[?parcelId=] — advice from the parcel's own history.
router.get('/prevention', authenticate, parcelFilterValidator, validate, prevention);

// POST /api/v1/scan/treatments/:id/follow-up — rate a treatment (append-only).
router.post('/treatments/:id/follow-up', authenticate, followUpValidator, validate, addFollowUp);

// POST /api/v1/scan/:id/treatments — record what was applied (append-only).
// There is no edit or delete route for either, and none may be added.
router.post('/:id/treatments', authenticate, treatmentValidator, validate, recordTreatment);

// GET /api/v1/scan/:id
router.get('/:id', authenticate, scanIdValidator, validate, getOne);

module.exports = router;
