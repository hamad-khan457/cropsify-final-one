const service = require('./recommendation.service');
const { success } = require('../../utils/response.utils');

async function create(req, res, next) {
  try {
    const recommendation = await service.recommendForParcel(req.user.sub, req.body);
    return success(res, { recommendation }, 'Crop recommendations generated', 201);
  } catch (err) { next(err); }
}

async function list(req, res, next) {
  try {
    const recommendations = await service.listForUser(req.user.sub, req.query.parcelId);
    return success(res, { recommendations }, 'Recommendation history fetched');
  } catch (err) { next(err); }
}

async function getOne(req, res, next) {
  try {
    const recommendation = await service.getForUser(req.params.id, req.user.sub);
    return success(res, { recommendation });
  } catch (err) { next(err); }
}

async function accept(req, res, next) {
  try {
    const recommendation = await service.acceptCrop(req.params.id, req.user.sub, req.body.cropId);
    return success(res, { recommendation }, 'Crop plan accepted');
  } catch (err) { next(err); }
}

module.exports = { create, list, getOne, accept };
