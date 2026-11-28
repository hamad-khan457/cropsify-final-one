const service = require('./announcement.service');
const { success } = require('../../utils/response.utils');

async function list(req, res, next) {
  try {
    return success(res, { announcements: await service.list() }, 'Announcements');
  } catch (err) { next(err); }
}

async function publish(req, res, next) {
  try {
    const data = await service.publish(req.user, req.body);
    return success(res, data, data.announcement.pushed_at
      ? `Announcement published to ${data.notified} people`
      : 'Announcement scheduled', 201);
  } catch (err) { next(err); }
}

async function end(req, res, next) {
  try {
    return success(res, { announcement: await service.end(req.user, req.params.id, req.body) }, 'Announcement ended');
  } catch (err) { next(err); }
}

async function active(req, res, next) {
  try {
    return success(res, { announcements: await service.active(req.user) }, 'Announcements');
  } catch (err) { next(err); }
}

async function dismiss(req, res, next) {
  try {
    await service.dismiss(req.user, req.params.id);
    return success(res, {}, 'Dismissed');
  } catch (err) { next(err); }
}

module.exports = { list, publish, end, active, dismiss };
