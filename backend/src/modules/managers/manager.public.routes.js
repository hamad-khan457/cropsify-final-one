const { Router } = require('express');
const rateLimit = require('express-rate-limit');
const controller = require('./manager.controller');

/**
 * Mounted at /invite, outside /api/v1: the page the invitation email links to,
 * opened in a phone's browser by someone who has no account yet. No auth — the
 * 256-bit token in the URL is the credential — so a modest per-IP limit keeps
 * it from being used to probe for tokens.
 */
const router = Router();

router.use(rateLimit({ windowMs: 15 * 60 * 1000, max: 60, standardHeaders: true, legacyHeaders: false }));
router.get('/:token', controller.invitationPage);

module.exports = router;
