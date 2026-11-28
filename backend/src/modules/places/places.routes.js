const { Router } = require('express');
const controller = require('./places.controller');
const v = require('./places.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');

const router = Router();

// Signed-in only: this spends a shared third-party service's goodwill, and the
// /api/v1 rate limiter only means something per account.
router.use(authenticate);

router.get('/search',  v.searchValidator,  validate, controller.search);
router.get('/reverse', v.reverseValidator, validate, controller.reverse);

module.exports = router;
