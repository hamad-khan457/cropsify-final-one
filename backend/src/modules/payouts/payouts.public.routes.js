const express = require('express');
const rateLimit = require('express-rate-limit');
const controller = require('./payouts.controller');

/**
 * Mounted at /api/v1/payouts/safepay: where Safepay sends the landowner's
 * browser after paying a manager. No login, and nothing here is trusted — each
 * visit only prompts the server to ask Safepay about a payment it already
 * knows. Webhooks arrive at the billing webhook (one endpoint per merchant),
 * which hands on trackers that are not Pro payments.
 */
const router = express.Router();

router.use(rateLimit({ windowMs: 15 * 60 * 1000, max: 120, standardHeaders: true, legacyHeaders: false }));
router.get('/return/:ref', controller.returnPage);
router.get('/cancel/:ref', controller.cancelPage);

module.exports = router;
