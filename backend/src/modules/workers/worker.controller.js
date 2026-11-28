const service = require('./worker.service');
const { success } = require('../../utils/response.utils');

async function register(req, res, next) {
  try {
    const worker = await service.registerWorker(req.user.sub, req.body);
    return success(res, { worker }, 'Worker registered', 201);
  } catch (err) { next(err); }
}

async function list(req, res, next) {
  try {
    const workers = await service.listWorkers(req.user.sub, {
      parcelId: req.query.parcelId, workDate: req.query.date,
    });
    return success(res, { workers }, 'Workers fetched');
  } catch (err) { next(err); }
}

async function directory(req, res, next) {
  try {
    const result = await service.directory(req.user.sub, {
      q: req.query.q, limit: req.query.limit, offset: req.query.offset,
    });
    return success(res, result, 'Workers fetched');
  } catch (err) { next(err); }
}

async function myProfile(req, res, next) {
  try {
    return success(res, { profile: await service.getMyProfile(req.user.sub) }, 'Profile fetched');
  } catch (err) { next(err); }
}

async function updateMyProfile(req, res, next) {
  try {
    const profile = await service.updateMyProfile(req.user.sub, req.body);
    return success(res, { profile }, 'Profile saved');
  } catch (err) { next(err); }
}

async function update(req, res, next) {
  try {
    const worker = await service.updateWorker(req.user.sub, req.params.id, req.body);
    return success(res, { worker }, 'Worker updated');
  } catch (err) { next(err); }
}

async function remove(req, res, next) {
  try {
    await service.removeWorker(req.user.sub, req.params.id);
    return success(res, {}, 'Worker removed');
  } catch (err) { next(err); }
}

async function checkIn(req, res, next) {
  try {
    const result = await service.checkIn(req.user.sub, {
      parcelId: req.body.parcelId,
      lat: req.body.lat === undefined ? null : Number(req.body.lat),
      lng: req.body.lng === undefined ? null : Number(req.body.lng),
      occurredAt: req.body.occurredAt || null,
    });
    const outside = result.attendance.is_within_geofence === false;
    return success(res, result,
      outside ? 'Checked in, but outside the farm boundary — your manager has been told'
              : 'Checked in', 201);
  } catch (err) { next(err); }
}

async function checkOut(req, res, next) {
  try {
    const attendance = await service.checkOut(req.user.sub, {
      parcelId: req.body.parcelId,
      occurredAt: req.body.occurredAt || null,
    });
    return success(res, { attendance }, 'Checked out');
  } catch (err) { next(err); }
}

async function attendanceForDate(req, res, next) {
  try {
    const attendance = await service.attendanceForDate(req.user.sub, {
      parcelId: req.query.parcelId, workDate: req.query.date,
    });
    return success(res, { attendance }, 'Attendance fetched');
  } catch (err) { next(err); }
}

async function attendanceForMonth(req, res, next) {
  try {
    const attendance = await service.attendanceForMonth(req.user.sub, req.params.id,
                                                        req.query.month);
    return success(res, { attendance }, 'Attendance fetched');
  } catch (err) { next(err); }
}

async function overrideAttendance(req, res, next) {
  try {
    const attendance = await service.overrideAttendance(req.user.sub, req.params.id, req.body);
    return success(res, { attendance }, 'Attendance updated');
  } catch (err) { next(err); }
}

async function recordAttendance(req, res, next) {
  try {
    const attendance = await service.recordAttendance(req.user.sub, req.params.id, req.body);
    return success(res, { attendance }, 'Attendance recorded', 201);
  } catch (err) { next(err); }
}

async function wages(req, res, next) {
  try {
    return success(res, await service.wagesFor(req.user.sub, req.params.id, req.query.month),
                   'Wages calculated');
  } catch (err) { next(err); }
}

async function rate(req, res, next) {
  try {
    const rating = await service.rateWorker(req.user.sub, req.params.id, req.body);
    return success(res, { rating }, 'Rating saved', 201);
  } catch (err) { next(err); }
}

async function performance(req, res, next) {
  try {
    const data = await service.performance(req.user.sub, req.params.id, { months: req.query.months });
    return success(res, data, 'Performance fetched');
  } catch (err) { next(err); }
}

async function listRatings(req, res, next) {
  try {
    return success(res, { ratings: await service.listRatings(req.user.sub, req.params.id) });
  } catch (err) { next(err); }
}

module.exports = {
  performance,
  register, list, update, remove, directory, myProfile, updateMyProfile,
  checkIn, checkOut, attendanceForDate, attendanceForMonth,
  overrideAttendance, recordAttendance, wages, rate, listRatings,
};
