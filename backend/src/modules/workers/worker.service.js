const repo = require('./worker.repository');
const { query } = require('../../config/database');
const { assertParcelAccess, accessibleParcelIds } = require('../parcels/parcel.access');
const notifications = require('../notifications/notification.service');

/**
 * FR1.38 / ER19: a check-in counts if the device is inside the parcel, or within
 * this much of its edge. GPS on a cheap handset under tree cover is routinely out
 * by tens of metres (LI-2), so a zero-tolerance fence would mark honest workers
 * absent — which is how a feature meant to build trust ends up destroying it.
 */
const GEOFENCE_TOLERANCE_METRES = 100;

/** Pakistan is UTC+5 all year; shift times are local. See notification.service. */
const PKT_OFFSET_MINUTES = 5 * 60;

/** FR1.42: what a day is worth, by how it was recorded. */
const WAGE_RULES = {
  present: (wage) => wage,
  late:    (wage, deductionPct) => wage * (1 - deductionPct / 100),
  absent:  () => 0,
  // Unpaid leave. A paid-leave policy would be a per-landowner setting; there is
  // no such setting yet, and inventing one silently would be worse than this.
  leave:   () => 0,
};

function notFound(what = 'Worker') {
  return Object.assign(new Error(`${what} not found`), { statusCode: 404 });
}

function invalid(message, field) {
  const err = new Error(message);
  err.statusCode = 422;
  if (field) err.errors = [{ field, message }];
  return err;
}

/** Minutes past local midnight, now, in PKT. */
function localMinutesNow(now = new Date()) {
  return (now.getUTCHours() * 60 + now.getUTCMinutes() + PKT_OFFSET_MINUTES) % (24 * 60);
}

function shiftMinutes(shiftStart) {
  const [h, m] = String(shiftStart || '08:00').split(':').map(Number);
  return (Number.isFinite(h) ? h : 8) * 60 + (Number.isFinite(m) ? m : 0);
}

/**
 * Present or late, decided from the server's clock against the worker's shift.
 * Exported so the tests can pin a time instead of waiting for one.
 */
function arrivalStatus(worker, now = new Date()) {
  const lateBy = localMinutesNow(now) - shiftMinutes(worker.shift_start);
  return { status: lateBy > 0 ? 'late' : 'present', lateByMinutes: Math.max(0, lateBy) };
}

// ---------------------------------------------------------------------------
// Workers
// ---------------------------------------------------------------------------

async function registerWorker(userId, body) {
  await assertParcelAccess(userId, body.parcelId, 'write');

  // Linking to a login is optional, but if one is named it must be a worker
  // account — otherwise a manager could quietly attach a landowner's user id.
  if (body.userId) {
    const { rows } = await query('SELECT id, role, is_active FROM users WHERE id = $1',
                                 [body.userId]);
    if (!rows[0] || rows[0].role !== 'worker' || !rows[0].is_active) {
      throw invalid('That account is not an active worker', 'userId');
    }
  }

  const worker = await repo.createWorker({ ...body, registeredBy: userId });

  if (worker.user_id) {
    await notifications.notify(worker.user_id, 'task_assigned', {
      title: 'You have been added to a farm',
      body: `Daily wage PKR ${Number(worker.daily_wage_pkr).toLocaleString()}`,
      entityType: 'parcel',
      entityId: worker.parcel_id,
    });
  }
  return worker;
}

async function listWorkers(userId, filters) {
  let parcelIds = await accessibleParcelIds(userId);
  if (filters.parcelId) {
    await assertParcelAccess(userId, filters.parcelId, 'read');
    parcelIds = [filters.parcelId];
  }
  return repo.listWorkers(parcelIds, filters);
}

/** The worker record plus the caller's access to its parcel. */
async function loadWorker(userId, workerId, capability = 'read') {
  const worker = await repo.findWorkerById(workerId);
  if (!worker || !worker.is_active) throw notFound();
  await assertParcelAccess(userId, worker.parcel_id, capability);
  return worker;
}

async function updateWorker(userId, workerId, body) {
  await loadWorker(userId, workerId, 'write');
  const updated = await repo.updateWorker(workerId, body);
  if (!updated) throw notFound();
  return updated;
}

async function removeWorker(userId, workerId) {
  await loadWorker(userId, workerId, 'write');
  if (!await repo.deactivateWorker(workerId)) throw notFound();
}

// ---------------------------------------------------------------------------
// Attendance
// ---------------------------------------------------------------------------

/**
 * A worker checking themselves in (FR1.38, ER19/ER20).
 *
 * Outside the fence the check-in is still recorded and flagged, never refused.
 * ER20 is explicit about this, and it is the right call: a rejected check-in
 * leaves no evidence at all, while a flagged one leaves the manager something to
 * review. The device's own clock is ignored entirely.
 */
async function checkIn(userId, { parcelId, lat, lng }, now = new Date()) {
  const workers = await repo.findWorkerByUser(userId, parcelId);
  if (!workers.length) {
    throw notFound('No worker record');
  }
  if (workers.length > 1 && !parcelId) {
    throw invalid('You work on more than one farm — say which one', 'parcelId');
  }
  const worker = workers[0];

  const { status, lateByMinutes } = arrivalStatus(worker, now);
  const record = await repo.checkIn({
    workerId: worker.id,
    parcelId: worker.parcel_id,
    lat, lng, status,
    toleranceMetres: GEOFENCE_TOLERANCE_METRES,
  });

  // The manager is told about a mismatch, not left to spot it (ER20).
  if (record.is_within_geofence === false) {
    const managers = await require('../parcels/parcel.access').managersOfParcel(worker.parcel_id);
    await notifications.notifyMany(managers, 'task_assigned', {
      title: `Location mismatch: ${worker.full_name}`,
      body: `Checked in about ${Math.round(Number(record.distance_m))} m outside the parcel.`,
      entityType: 'parcel',
      entityId: worker.parcel_id,
    });
  }

  return { attendance: record, worker, lateByMinutes };
}

async function checkOut(userId, { parcelId } = {}) {
  const workers = await repo.findWorkerByUser(userId, parcelId);
  if (!workers.length) throw notFound('No worker record');

  const record = await repo.checkOut(workers[0].id);
  if (!record) throw invalid('You have not checked in today, or have already checked out');
  return record;
}

/**
 * The manager correcting a day (FR1.30).
 *
 * A reason is mandatory and stored with the manager's id: an attendance record
 * that can be changed without trace is worth nothing as evidence, which is the
 * only reason to keep it.
 */
async function overrideAttendance(userId, attendanceId, { status, reason }) {
  const record = await repo.findAttendanceById(attendanceId);
  if (!record) throw notFound('Attendance record');
  await assertParcelAccess(userId, record.parcel_id, 'write');

  if (!reason || !reason.trim()) {
    throw invalid('Say why you are changing this record', 'reason');
  }
  const updated = await repo.overrideAttendance(attendanceId, {
    status, reason: reason.trim(), actorId: userId,
  });
  if (!updated) throw notFound('Attendance record');
  return updated;
}

/** Marking a day directly — absent, on leave — without the worker's device. */
async function recordAttendance(userId, workerId, { workDate, status, reason }) {
  const worker = await loadWorker(userId, workerId, 'write');
  if (!reason || !reason.trim()) {
    throw invalid('Say why you are recording this by hand', 'reason');
  }
  return repo.upsertAttendance({
    workerId, parcelId: worker.parcel_id,
    workDate: workDate || new Date().toISOString().slice(0, 10),
    status, reason: reason.trim(), actorId: userId,
  });
}

async function attendanceForDate(userId, filters) {
  let parcelIds = await accessibleParcelIds(userId);
  if (filters.parcelId) {
    await assertParcelAccess(userId, filters.parcelId, 'read');
    parcelIds = [filters.parcelId];
  }
  return repo.attendanceForDate(parcelIds, filters);
}

async function attendanceForMonth(userId, workerId, month) {
  await loadWorker(userId, workerId, 'read');
  return repo.attendanceForMonth(workerId, month || new Date().toISOString().slice(0, 10));
}

// ---------------------------------------------------------------------------
// Wages
// ---------------------------------------------------------------------------

/**
 * A month's pay, computed from attendance (FR1.42).
 *
 * Never stored, never accepted from a client. The breakdown is returned with the
 * total so a worker can see exactly how it was reached — FR1.11's whole point is
 * that wages stop being something a worker has to take on trust.
 */
async function wagesFor(userId, workerId, month) {
  const worker = await repo.findWorkerById(workerId);
  if (!worker) throw notFound();

  // A worker may always see their own pay, even though they have no parcel access.
  if (worker.user_id !== userId) {
    await assertParcelAccess(userId, worker.parcel_id, 'read');
  }

  const period = month || new Date().toISOString().slice(0, 10);
  const totals = await repo.monthlyTotals(workerId, period);
  const wage = Number(worker.daily_wage_pkr);
  const deduction = worker.late_deduction_pct;

  const lines = Object.entries(WAGE_RULES).map(([status, rule]) => {
    const days = totals[status] || 0;
    const perDay = rule(wage, deduction);
    return { status, days, perDayPkr: Math.round(perDay), totalPkr: Math.round(perDay * days) };
  });

  return {
    workerId,
    workerName: worker.full_name,
    month: period.slice(0, 7),
    dailyWagePkr: wage,
    lateDeductionPct: deduction,
    lines,
    daysWorked: (totals.present || 0) + (totals.late || 0),
    locationMismatches: totals.location_mismatch || 0,
    totalPkr: lines.reduce((sum, l) => sum + l.totalPkr, 0),
  };
}

// ---------------------------------------------------------------------------
// Ratings
// ---------------------------------------------------------------------------

async function rateWorker(userId, workerId, { stars, feedback }) {
  await loadWorker(userId, workerId, 'write');
  // FR1.33 sets the floor at 10 characters: "good" is not feedback.
  if (!feedback || feedback.trim().length < 10) {
    throw invalid('Write at least 10 characters of feedback', 'feedback');
  }
  return repo.rateWorker({ workerId, managerId: userId, stars, feedback: feedback.trim() });
}

async function listRatings(userId, workerId) {
  await loadWorker(userId, workerId, 'read');
  return repo.listWorkerRatings(workerId);
}

module.exports = {
  registerWorker, listWorkers, updateWorker, removeWorker,
  checkIn, checkOut, overrideAttendance, recordAttendance,
  attendanceForDate, attendanceForMonth, wagesFor,
  rateWorker, listRatings, arrivalStatus,
  GEOFENCE_TOLERANCE_METRES, WAGE_RULES,
};
