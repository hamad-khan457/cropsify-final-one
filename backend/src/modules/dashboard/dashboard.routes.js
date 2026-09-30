const { Router } = require('express');
const { query } = require('express-validator');
const service = require('./dashboard.service');
const { success } = require('../../utils/response.utils');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');

const router = Router();

router.use(authenticate);

// Scoped to whatever parcels the caller can reach, so a manager gets the same
// screen narrowed to their own farms rather than a separate endpoint.

router.get('/',
  [query('parcelId').optional().isUUID().withMessage('A valid parcelId is required')],
  validate,
  async (req, res, next) => {
    try {
      const data = await service.overview(req.user.sub, { parcelId: req.query.parcelId });
      return success(res, data, 'Dashboard fetched');
    } catch (err) { next(err); }
  });

// Composed live rather than read from today's stored copy: opening the app at
// noon should show the farm as it is now, while the 7am briefing stays the record
// of what was pushed this morning.
router.get('/briefing',
  async (req, res, next) => {
    try {
      return success(res, await service.briefingFor(req.user.sub), 'Briefing composed');
    } catch (err) { next(err); }
  });

router.get('/briefings',
  [query('limit').optional().isInt({ min: 1, max: 60 })],
  validate,
  async (req, res, next) => {
    try {
      const briefings = await service.listBriefings(req.user.sub, {
        limit: Math.min(parseInt(req.query.limit, 10) || 14, 60),
      });
      return success(res, { briefings }, 'Past briefings fetched');
    } catch (err) { next(err); }
  });

module.exports = router;
