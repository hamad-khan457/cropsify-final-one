const express  = require('express');
const { predict, history, getOne } = require('./scan.controller');
const { submitScanValidator } = require('./scan.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');

const router = express.Router();

// POST /api/v1/scan/predict — inference runs on-device; this persists the result.
router.post('/predict', authenticate, submitScanValidator, validate, predict);

// GET /api/v1/scan/history
router.get('/history', authenticate, history);

// GET /api/v1/scan/:id
router.get('/:id', authenticate, getOne);

module.exports = router;
