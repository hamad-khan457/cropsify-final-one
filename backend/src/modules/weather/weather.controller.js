const service = require('./weather.service');
const { success } = require('../../utils/response.utils');

async function forParcel(req, res, next) {
  try {
    const data = await service.forParcel(req.user.sub, req.params.id, {
      days: Math.min(parseInt(req.query.days, 10) || 7, 14),
    });
    return success(res, data, data.hasData
      ? 'Weather fetched'
      : 'No weather data yet for this parcel');
  } catch (err) { next(err); }
}

async function parcelSummaries(req, res, next) {
  try {
    const parcels = await service.parcelSummaries(req.user.sub);
    return success(res, { parcels }, 'Parcel weather fetched');
  } catch (err) { next(err); }
}

async function sprayWindows(req, res, next) {
  try {
    const windows = await service.sprayWindows(req.user.sub, req.params.id, {
      days: Math.min(parseInt(req.query.days, 10) || 5, 7),
    });
    return success(res, { windows }, 'Spray windows calculated');
  } catch (err) { next(err); }
}

async function history(req, res, next) {
  try {
    const data = await service.history(req.user.sub, req.params.id, {
      from: req.query.from, to: req.query.to,
    });
    return success(res, data, 'Weather history fetched');
  } catch (err) { next(err); }
}

async function advisory(req, res, next) {
  try {
    const data = await service.cropAdvisory(req.user.sub, req.params.id);
    return success(res, data, data.general
      ? 'General weather advice — no active crop plan'
      : 'Crop advisory fetched');
  } catch (err) { next(err); }
}

async function listAlerts(req, res, next) {
  try {
    const alerts = await service.listAlerts(req.user.sub, {
      parcelId: req.query.parcelId,
      includeAcknowledged: req.query.includeAcknowledged === 'true',
    });
    return success(res, { alerts }, 'Weather alerts fetched');
  } catch (err) { next(err); }
}

async function acknowledgeAlert(req, res, next) {
  try {
    const alert = await service.acknowledgeAlert(req.user.sub, req.params.id);
    return success(res, { alert }, 'Alert acknowledged');
  } catch (err) { next(err); }
}

async function irrigation(req, res, next) {
  try {
    const plan = await service.irrigationPlan(req.user.sub, req.params.id);
    return success(res, { irrigation: plan }, plan.status === 'ok'
      ? 'Irrigation plan fetched'
      : 'No irrigation plan for this parcel yet');
  } catch (err) { next(err); }
}

async function scheduleIrrigation(req, res, next) {
  try {
    const result = await service.scheduleIrrigation(req.user.sub, req.params.id,
      { date: req.body.date });
    return success(res, result, result.created
      ? 'Irrigation added to the calendar and assigned'
      : 'The calendar watering and its task were moved to match the plan',
    result.created ? 201 : 200);
  } catch (err) { next(err); }
}

module.exports = {
  forParcel, parcelSummaries, sprayWindows, history, advisory, listAlerts, acknowledgeAlert,
  irrigation, scheduleIrrigation,
};
