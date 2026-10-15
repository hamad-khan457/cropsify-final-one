/**
 * Admin access to the crop recommendation microservice (cropsify-agro-service).
 *
 *   GET  /api/v1/admin/agro/kb/<path>   knowledge-base reads    -> service /api/v1/<path>
 *   ANY  /api/v1/admin/agro/<path>      the service's admin API -> service /api/v1/admin/<path>
 *        training/yields, training/prices, training/models, training/summary,
 *        crops, calendar, zones/:id/crops, districts/:name, reload, audit
 *
 * The gateway authenticates the admin; the service trusts only the gateway's
 * X-Service-Token and records `admin_user_id` in its audit log — always taken from
 * the verified JWT here, never from what the client sent.
 */
const { Router } = require('express');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');
const { success, error } = require('../../utils/response.utils');
const { agroRequest, adminToken } = require('../../utils/agro.client');

const router = Router();

router.use(authenticate, authorize('admin'));

const KB_READ_ROOTS = new Set(['crops', 'zones', 'calendar', 'sources', 'health']);

// Calls that outlast the client's default timeout. The AMIS import fetches ~20 pages
// from a slow government site; a run of a few minutes is normal.
const SLOW_PATHS = { 'training/prices/import-amis': 10 * 60 * 1000 };

/** Re-encode each path segment; refuse dot segments so a path cannot climb out. */
function servicePath(raw) {
  const segments = (raw || '').split('/').filter(Boolean);
  if (!segments.length || segments.some((s) => s === '.' || s === '..')) return null;
  return segments.map(encodeURIComponent).join('/');
}

function stringQuery(q) {
  return Object.fromEntries(Object.entries(q).filter(([, v]) => typeof v === 'string'));
}

router.get('/kb/*', async (req, res, next) => {
  try {
    const path = servicePath(req.params[0]);
    if (!path || !KB_READ_ROOTS.has(path.split('/')[0])) {
      return error(res, 'Unknown knowledge-base resource', 404);
    }
    const { data } = await agroRequest('GET', `/${path}`, { token: adminToken(), query: stringQuery(req.query) });
    return success(res, data);
  } catch (err) { next(err); }
});

router.all('/*', async (req, res, next) => {
  try {
    const path = servicePath(req.params[0]);
    if (!path) return error(res, 'Unknown recommendation-service resource', 404);
    const isRead = req.method === 'GET' || req.method === 'HEAD';
    const body = isRead ? undefined : { ...req.body, admin_user_id: req.user.sub };
    const { status, data } = await agroRequest(req.method, `/admin/${path}`, {
      token: adminToken(),
      body,
      query: stringQuery(req.query),
      timeoutMs: SLOW_PATHS[path],
    });
    return success(res, data, 'Success', status);
  } catch (err) { next(err); }
});

module.exports = router;
