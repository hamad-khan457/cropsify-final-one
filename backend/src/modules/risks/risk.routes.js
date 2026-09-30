const { Router } = require('express');
const { param, query, body } = require('express-validator');
const service = require('./risk.service');
const { success } = require('../../utils/response.utils');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');

const router = Router();

const SOURCES = ['satellite', 'weather', 'disease', 'agent', 'manual'];
const STATUSES = ['open', 'assigned', 'resolved', 'dismissed'];
const SEVERITIES = ['low', 'medium', 'high', 'critical'];

router.use(authenticate);

// Read and close only. There is deliberately no create route — risks are filed by
// agents through risk.service — and no delete route, because FR3.5 requires the
// log to be permanent. Do not add either.

router.get('/',
  [
    query('parcelId').optional().isUUID().withMessage('A valid parcelId is required'),
    query('status').optional().isIn(STATUSES)
      .withMessage(`status must be one of: ${STATUSES.join(', ')}`),
    query('source').optional().isIn(SOURCES)
      .withMessage(`source must be one of: ${SOURCES.join(', ')}`),
    query('severity').optional().isIn(SEVERITIES),
    query('limit').optional().isInt({ min: 1, max: 100 }),
    query('offset').optional().isInt({ min: 0 }),
  ],
  validate,
  async (req, res, next) => {
    try {
      const risks = await service.list(req.user.sub, {
        parcelId: req.query.parcelId,
        status: req.query.status,
        source: req.query.source,
        severity: req.query.severity,
        limit: Math.min(parseInt(req.query.limit, 10) || 50, 100),
        offset: parseInt(req.query.offset, 10) || 0,
      });
      return success(res, { risks }, 'Risk log fetched');
    } catch (err) { next(err); }
  });

router.get('/summary',
  [query('parcelId').optional().isUUID()],
  validate,
  async (req, res, next) => {
    try {
      return success(res, await service.summary(req.user.sub,
        { parcelId: req.query.parcelId }), 'Risk summary');
    } catch (err) { next(err); }
  });

router.get('/:id',
  [param('id').isUUID().withMessage('A valid risk id is required')],
  validate,
  async (req, res, next) => {
    try {
      return success(res, { risk: await service.getOne(req.user.sub, req.params.id) });
    } catch (err) { next(err); }
  });

router.post('/:id/resolve',
  [
    param('id').isUUID().withMessage('A valid risk id is required'),
    body('status').optional().isIn(['resolved', 'dismissed'])
      .withMessage('status must be resolved or dismissed'),
    body('note').trim().notEmpty().withMessage('Say what was done about it')
      .isLength({ min: 3, max: 2000 }),
  ],
  validate,
  async (req, res, next) => {
    try {
      const risk = await service.resolve(req.user.sub, req.params.id, {
        status: req.body.status || 'resolved',
        note: req.body.note,
      });
      return success(res, { risk }, 'Risk closed');
    } catch (err) { next(err); }
  });

module.exports = router;
