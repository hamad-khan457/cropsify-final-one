const { Router } = require('express');
const controller = require('./agents.controller');
const v = require('./agents.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');

/**
 * Mounted at /api/v1/admin/agents: every AI agent run with its steps, and
 * "simulate trigger" for testing and the demo (the run is marked simulated).
 */
const router = Router();
router.use(authenticate, authorize('admin'));

router.get('/runs', v.listRunsValidator, validate, controller.listRuns);
router.get('/runs/:id', v.runIdValidator, validate, controller.getRun);
router.post('/simulate', v.simulateValidator, validate, controller.simulate);

module.exports = router;
