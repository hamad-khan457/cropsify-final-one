const service = require('./moderation.service');
const { success } = require('../../utils/response.utils');

async function report(req, res, next) {
  try {
    const { report: r, alreadyReported } = await service.report(req.user, req.body);
    return success(res, { report: { id: r.id, status: r.status }, alreadyReported },
      alreadyReported ? 'You have already reported this' : 'Thanks — a moderator will look at it',
      alreadyReported ? 200 : 201);
  } catch (err) { next(err); }
}

async function mine(req, res, next) {
  try {
    return success(res, { notices: await service.mine(req.user) }, 'Moderation notices');
  } catch (err) { next(err); }
}

async function appeal(req, res, next) {
  try {
    const r = await service.appeal(req.user, req.params.id, req.body);
    return success(res, { report: { id: r.id, status: r.status } }, 'Appeal sent — a moderator will review it');
  } catch (err) { next(err); }
}

async function queue(req, res, next) {
  try {
    const { status, source, entityType, page, limit } = req.query;
    return success(res, await service.queue({ status, source, entityType, page, limit }), 'Moderation queue');
  } catch (err) { next(err); }
}

async function resolve(req, res, next) {
  try {
    const report = await service.resolve(req.user, req.params.id, req.body);
    return success(res, { report }, `Report ${report.status}`);
  } catch (err) { next(err); }
}

async function decideAppeal(req, res, next) {
  try {
    const report = await service.decideAppeal(req.user, req.params.id, req.body);
    return success(res, { report }, `Appeal ${report.status}`);
  } catch (err) { next(err); }
}

module.exports = { report, mine, appeal, queue, resolve, decideAppeal };
