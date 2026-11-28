const service = require('./settings.service');
const { success } = require('../../utils/response.utils');

async function list(req, res, next) {
  try {
    return success(res, { settings: await service.list() }, 'System settings');
  } catch (err) { next(err); }
}

async function update(req, res, next) {
  try {
    const setting = await service.update(req.user, req.params.key, req.body.value, req.body.reason);
    return success(res, { setting }, 'Setting saved');
  } catch (err) { next(err); }
}

async function history(req, res, next) {
  try {
    return success(res, { history: await service.history(req.query.key) }, 'Setting changes');
  } catch (err) { next(err); }
}

async function integrations(req, res, next) {
  try {
    return success(res, { integrations: await service.integrations() }, 'Integration status');
  } catch (err) { next(err); }
}

async function clientSettings(req, res, next) {
  try {
    return success(res, await service.clientSettings(), 'App settings');
  } catch (err) { next(err); }
}

module.exports = { list, update, history, integrations, clientSettings };
