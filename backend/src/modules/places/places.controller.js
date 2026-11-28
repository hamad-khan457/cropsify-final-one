const service = require('./places.service');
const { success } = require('../../utils/response.utils');

async function search(req, res, next) {
  try {
    const places = await service.search(req.query.q, {
      lat: req.query.lat,
      lon: req.query.lon,
      limit: req.query.limit,
    });
    return success(res, { places }, 'Places found');
  } catch (err) { next(err); }
}

async function reverse(req, res, next) {
  try {
    const place = await service.reverse(req.query.lat, req.query.lon);
    return success(res, { place }, place ? 'Place found' : 'No named place nearby');
  } catch (err) { next(err); }
}

module.exports = { search, reverse };
