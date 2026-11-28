const service = require('./scan.service');
const { success } = require('../../utils/response.utils');

async function predict(req, res, next) {
  try {
    const { parcelId, crop } = req.body;
    const scan = await service.submitScan(req.user.sub, parcelId, crop, req.body);
    // Flat shape (not the {success,data} envelope) — the mobile client parses this directly.
    return res.json(scan);
  } catch (err) { next(err); }
}

async function history(req, res, next) {
  try {
    const scans = await service.getHistory(req.user.sub, { parcelId: req.query.parcelId });
    return success(res, { scans }, 'Scan history fetched');
  } catch (err) { next(err); }
}

async function getOne(req, res, next) {
  try {
    const scan = await service.getScanById(req.params.id, req.user.sub);
    return success(res, { scan });
  } catch (err) { next(err); }
}

async function recordTreatment(req, res, next) {
  try {
    const treatment = await service.recordTreatment(req.user.sub, req.params.id, req.body);
    return success(res, { treatment }, 'Treatment recorded', 201);
  } catch (err) { next(err); }
}

async function addFollowUp(req, res, next) {
  try {
    const followUp = await service.addFollowUp(req.user.sub, req.params.id, req.body);
    return success(res, { followUp }, 'Follow-up recorded', 201);
  } catch (err) { next(err); }
}

async function insights(req, res, next) {
  try {
    const items = await service.insights(req.user.sub, { parcelId: req.query.parcelId });
    return success(res, { insights: items }, 'Disease insights');
  } catch (err) { next(err); }
}

async function prevention(req, res, next) {
  try {
    const result = await service.prevention(req.user.sub, { parcelId: req.query.parcelId });
    return success(res, result, 'Prevention advice');
  } catch (err) { next(err); }
}

module.exports = { predict, history, getOne, recordTreatment, addFollowUp, insights, prevention };
