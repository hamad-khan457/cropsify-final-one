const service = require('./satellite.service');
const { success } = require('../../utils/response.utils');

async function parcelHealth(req, res, next) {
  try {
    const data = await service.parcelHealth(req.user.sub, req.params.id, {
      includePixels: req.query.pixels !== 'false',
    });
    return success(res, data, data.hasData
      ? 'Satellite health fetched'
      : 'No satellite data yet for this parcel');
  } catch (err) { next(err); }
}

async function history(req, res, next) {
  try {
    const scenes = await service.history(req.user.sub, req.params.id, {
      limit: parseInt(req.query.limit, 10) || 26,
    });
    return success(res, { scenes }, 'Satellite history fetched');
  } catch (err) { next(err); }
}

async function getZone(req, res, next) {
  try {
    const zone = await service.getZone(req.user.sub, req.params.id);
    return success(res, { zone }, 'Zone fetched');
  } catch (err) { next(err); }
}

module.exports = { parcelHealth, history, getZone };
