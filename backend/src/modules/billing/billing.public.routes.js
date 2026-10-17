const express = require('express');
const rateLimit = require('express-rate-limit');
const controller = require('./billing.controller');

/**
 * Mounted at /api/v1/billing/safepay, before the JSON parser and the logged-in
 * billing routes: what Safepay's side calls, with no Cropsify login.
 *
 *  GET  /return/:ref   the browser after a payment
 *  GET  /cancel/:ref   the browser after "cancel" on the checkout page
 *  POST /webhook       Safepay's servers (raw body, for the signature)
 *
 * None of them is trusted: each only prompts the server to ask Safepay about a
 * payment it already knows. A per-IP limit keeps the pages from being used to
 * make the server call Safepay in a loop.
 */
const router = express.Router();

router.use(rateLimit({ windowMs: 15 * 60 * 1000, max: 120, standardHeaders: true, legacyHeaders: false }));
router.get('/return/:ref', controller.returnPage);
router.get('/cancel/:ref', controller.cancelPage);
router.post('/webhook', express.raw({ type: '*/*', limit: '1mb' }), controller.webhook);

module.exports = router;
