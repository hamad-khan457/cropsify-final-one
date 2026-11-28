const service = require('./report.service');
const { success } = require('../../utils/response.utils');

/** The file itself, not the JSON envelope: a browser saves it as a download. */
async function exportData(req, res, next) {
  try {
    const { dataset, format, from, to } = req.query;
    const file = await service.exportFor(req.user, { dataset, format, from, to });
    res.type(file.contentType);
    res.set('Content-Disposition', `attachment; filename="${file.filename}"`);
    res.set('X-Row-Count', String(file.rowCount));
    return res.send(file.content);
  } catch (err) { next(err); }
}

async function listSchedules(req, res, next) {
  try {
    return success(res, { schedules: await service.listSchedules() }, 'Report schedules');
  } catch (err) { next(err); }
}

async function createSchedule(req, res, next) {
  try {
    return success(res, { schedule: await service.createSchedule(req.user, req.body) }, 'Report scheduled', 201);
  } catch (err) { next(err); }
}

async function disableSchedule(req, res, next) {
  try {
    const schedule = await service.disableSchedule(req.user, req.params.id, req.body);
    return success(res, { schedule }, 'Schedule switched off');
  } catch (err) { next(err); }
}

module.exports = { exportData, listSchedules, createSchedule, disableSchedule };
