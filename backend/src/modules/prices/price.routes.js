const { Router } = require('express');
const controller = require('./price.controller');
const v = require('./price.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');

const router = Router();

// Read-only. A price is written by an admin through /admin/agro/training/prices or
// by the AMIS import job — never by the app, whose figures feed every profit estimate.
router.use(authenticate, authorize('landowner', 'manager'));

router.get('/',                v.boardValidator,   validate, controller.board);
router.get('/:cropId/history', v.historyValidator, validate, controller.history);
router.get('/:cropId/markets', v.marketsValidator, validate, controller.markets);

module.exports = router;
