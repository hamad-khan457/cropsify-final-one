const repo = require('./worker.repository');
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

function conflict(message) {
  return Object.assign(new Error(message), { statusCode: 409 });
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
  // This is also how a worker is hired from the directory, so the name and
  // phone are the account's own, never what the client sent.
  let { fullName, phone } = body;
  if (body.userId) {
    const account = await repo.findWorkerAccount(body.userId);
    if (!account || account.role !== 'worker' || !account.is_active) {
      throw invalid('That account is not an active worker', 'userId');
    }
    if (!account.is_available) {
      throw conflict(`${account.full_name} is not taking on work right now`);
    }
    fullName = account.full_name;
    phone = account.phone || phone;
  }

  // The manager knows the worker's phone, not their account id. Without a link
  // the worker's own app has no record to check in against or be paid from, so
  // an active worker login with this number is linked here.
  let linkedUserId = body.userId;
  if (!linkedUserId && phone) {
    linkedUserId = (await repo.findWorkerAccountByPhone(phone))?.id;
  }

  // One live record per person per parcel (idx_workers_active_user). Said in
  // words here rather than left to the index's generic 409.
  if (linkedUserId && await repo.isWorkerOnParcel(linkedUserId, body.parcelId)) {
    throw conflict(`${fullName} already works on this parcel`);
  }

  const worker = await repo.createWorker({
    ...body, fullName, phone, userId: linkedUserId, registeredBy: userId,
  });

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

  // A worker reaches no parcel (parcel.access), but must still see their own
  // record — the app needs its id to ask for their attendance and pay. Only
  // their own rows: a worker never sees a co-worker's wage.
  if (!parcelIds.length) {
    const own = await repo.findWorkerByUser(userId, filters.parcelId);
    if (!own.length) return [];
    return repo.listWorkers(own.map((w) => w.parcel_id), { ...filters, ownerUserId: userId });
  }

  if (filters.parcelId) {
    await assertParcelAccess(userId, filters.parcelId, 'read');
    parcelIds = [filters.parcelId];
  }
  return repo.listWorkers(parcelIds, filters);
}

// ---------------------------------------------------------------------------
// Finding workers to hire
// ---------------------------------------------------------------------------

/**
 * Province and country names are dropped from a manager's places: matching on
 * "Punjab" would call half the country local.
 */
const TOO_BROAD = new Set([
  'pakistan', 'punjab', 'sindh', 'sind', 'balochistan', 'baluchistan', 'khyber pakhtunkhwa',
  'kpk', 'kp', 'gilgit-baltistan', 'gilgit baltistan', 'azad kashmir', 'ajk',
  'islamabad capital territory', 'ict',
]);

/**
 * "Chak 12 North, Multan, Punjab" → ["Chak 12 North", "Multan"]. Every part
 * finer than a province, deduplicated. `%` and `_` are removed so a place name
 * can never act as an ILIKE wildcard.
 */
function regionTerms(places) {
  const seen = new Map();
  for (const place of places) {
    for (const part of String(place || '').split(',')) {
      const term = part.replace(/[%_\\]/g, '').trim();
      const key = term.toLowerCase();
      if (term.length >= 3 && !TOO_BROAD.has(key) && !seen.has(key)) seen.set(key, term);
    }
  }
  return [...seen.values()];
}

/**
 * The manager's hiring directory: workers in their region, or — with `q` —
 * anyone on Cropsify who matches. The region is the manager's own location and
 * their parcels' locations; it is returned so the screen can say what "near
 * you" was taken to mean.
 */
async function directory(managerId, { q, limit = 30, offset = 0 } = {}) {
  const [parcelIds, places] = await Promise.all([
    accessibleParcelIds(managerId),
    repo.regionPlaces(managerId),
  ]);
  const region = regionTerms(places);
  const search = q && q.trim().length >= 2 ? q.trim() : null;
  const workers = await repo.directory({
    parcelIds, regionTerms: region, q: search, limit, offset,
  });
  return { region, workers };
}

/** A worker's own profile, as an empty one when they have never saved it. */
async function getMyProfile(userId) {
  return await repo.getProfile(userId) || {
    user_id: userId, location: null, skills: [], years_experience: null, is_available: true,
  };
}

function updateMyProfile(userId, body) {
  const skills = Array.isArray(body.skills)
    ? [...new Set(body.skills.map((s) => String(s).trim()).filter(Boolean))]
    : undefined;
  return repo.upsertProfile(userId, {
    location: body.location === undefined ? undefined : String(body.location || '').trim(),
    skills,
    yearsExperience: body.yearsExperience,
    isAvailable: body.isAvailable,
  });
}

/** The worker record plus the caller's access to its parcel. */
async function loadWorker(userId, workerId, capability = 'read') {
  const worker = await repo.findWorkerById(workerId);
  if (!worker || !worker.is_active) throw notFound();
  await assertParcelAccess(userId, worker.parcel_id, capability);
  return worker;
}

/** As [loadWorker] for reading, but a worker may always read their own record. */
async function loadWorkerOrSelf(userId, workerId) {
  const worker = await repo.findWorkerById(workerId);
  if (!worker || !worker.is_active) throw notFound();
  if (worker.user_id !== userId) await assertParcelAccess(userId, worker.parcel_id, 'read');
  return worker;
}

async function updateWorker(userId, workerId, body) {
  await loadWorker(userId, workerId, 'write');
  const updated = await repo.updateWorker(workerId, body);
  if (!updated) throw notFound();
  return updated;
}

/** A worker the caller may pay or remove (write access to their parcel). */
const workerToPay = (userId, workerId) => loadWorker(userId, workerId, 'write');

/**
 * Take a worker off their parcel once their "Pay & remove" is paid. The
 * caller's access was checked when the payment was made; Safepay's answer can
 * come later, from the job or a webhook, with no caller at all.
 */
async function endAfterSettlement(workerId) {
  await repo.deactivateWorker(workerId);
}

/** Remove a worker — refused with 409 UNPAID_WAGES while they have days unpaid. */
async function removeWorker(userId, workerId) {
  const worker = await loadWorker(userId, workerId, 'write');
  // Required here, not at the top: wages.service requires this module.
  await require('../wages/wages.service').assertNoUnpaidWages(worker);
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
/** How old a queued (offline) check-in or check-out may be when it arrives. */
const OFFLINE_WINDOW_HOURS = 48;
/** Phone clocks drift; a few minutes "in the future" is not a lie. */
const CLOCK_SKEW_MS = 2 * 60 * 1000;

/**
 * The time a queued action really happened, or null for a live one.
 *
 * A device clock can be set by hand (FR1.39), so the phone's time is accepted
 * only for work queued offline, only within the last 48 hours and never in the
 * future — and the record is marked `recorded_offline` with the server's own
 * receive time beside it, for the manager to see and override.
 */
function offlineTime(occurredAt, now) {
  if (!occurredAt) return null;
  const at = new Date(occurredAt);
  if (Number.isNaN(at.getTime())) throw invalid('occurredAt must be a time', 'occurredAt');
  if (at.getTime() > now.getTime() + CLOCK_SKEW_MS) {
    throw invalid('That time is in the future — check the phone\'s clock', 'occurredAt');
  }
  if (now.getTime() - at.getTime() > OFFLINE_WINDOW_HOURS * 3600 * 1000) {
    throw invalid(`Offline records older than ${OFFLINE_WINDOW_HOURS} hours are not accepted — `
      + 'ask your manager to record the day', 'occurredAt');
  }
  return at;
}

async function checkIn(userId, { parcelId, lat, lng, occurredAt }, now = new Date()) {
  const workers = await repo.findWorkerByUser(userId, parcelId);
  if (!workers.length) {
    throw notFound('No worker record');
  }
  if (workers.length > 1 && !parcelId) {
    throw invalid('You work on more than one farm — say which one', 'parcelId');
  }
  const worker = workers[0];

  const offlineAt = offlineTime(occurredAt, now);
  // Late or on time by when they actually arrived, not when the signal came back.
  const { status, lateByMinutes } = arrivalStatus(worker, offlineAt || now);
  const record = await repo.checkIn({
    workerId: worker.id,
    parcelId: worker.parcel_id,
    lat, lng, status,
    toleranceMetres: GEOFENCE_TOLERANCE_METRES,
    occurredAt: offlineAt,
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

async function checkOut(userId, { parcelId, occurredAt } = {}, now = new Date()) {
  const workers = await repo.findWorkerByUser(userId, parcelId);
  if (!workers.length) throw notFound('No worker record');

  const record = await repo.checkOut(workers[0].id, { occurredAt: offlineTime(occurredAt, now) });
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
  await loadWorkerOrSelf(userId, workerId);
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

/**
 * What a worker earned between two dates (inclusive), by the same rules as the
 * month (FR1.42). Internal: the caller has already checked access — the wage
 * requests module, which turns this into a request the landowner approves.
 */
async function periodWage(worker, from, to) {
  const totals = await repo.periodTotals(worker.id, from, to);
  const wage = Number(worker.daily_wage_pkr);
  const deduction = Number(worker.late_deduction_pct) || 0;
  const perDay = (status) => WAGE_RULES[status](wage, deduction);
  const earned = Object.keys(WAGE_RULES)
    // Rounded per status line, exactly as the month view (wagesFor) rounds it.
    .reduce((sum, status) => sum + Math.round(perDay(status) * (totals[status] || 0)), 0);
  return {
    present: totals.present || 0,
    late: totals.late || 0,
    absent: totals.absent || 0,
    leave: totals.leave || 0,
    locationMismatches: totals.location_mismatch || 0,
    dailyWagePkr: wage,
    lateDeductionPct: deduction,
    earnedPkr: earned,
  };
}

/** Active workers on a parcel the caller may write to — the crew a wage request covers. */
async function crewOf(userId, parcelId) {
  await assertParcelAccess(userId, parcelId, 'write');
  return repo.listWorkers([parcelId], { parcelId });
}

// ---------------------------------------------------------------------------
// Ratings
// ---------------------------------------------------------------------------

async function rateWorker(userId, workerId, { stars, feedback, trainingTopics, trainingNote }) {
  await loadWorker(userId, workerId, 'write');
  // FR1.33 sets the floor at 10 characters: "good" is not feedback.
  if (!feedback || feedback.trim().length < 10) {
    throw invalid('Write at least 10 characters of feedback', 'feedback');
  }
  const rating = await repo.rateWorker({
    workerId, managerId: userId, stars, feedback: feedback.trim(),
    trainingTopics: [...new Set(trainingTopics || [])], trainingNote: trainingNote?.trim() || null,
  });
  await require('../moderation/moderation.service').screen({
    entityType: 'worker_rating', entityId: rating.id, ownerId: userId, text: rating.feedback,
  });
  return rating;
}

async function listRatings(userId, workerId) {
  await loadWorker(userId, workerId, 'read');
  return repo.listWorkerRatings(workerId);
}

/**
 * How a worker is doing over time (M1 FE-7): one row per month for the last
 * `months`, and the training most recently recommended. Read by anyone who may
 * read the worker; every figure comes from stored ratings, attendance and jobs.
 */
async function performance(userId, workerId, { months = 6 } = {}) {
  await loadWorker(userId, workerId, 'read');
  const [rows, ratings] = await Promise.all([
    repo.monthlyPerformance(workerId, months),
    repo.listWorkerRatings(workerId),
  ]);
  const latestTraining = ratings.find((r) => (r.training_topics || []).length || r.training_note);
  return {
    months: rows.map((r) => ({
      month: r.month,
      avg_stars: r.avg_stars === null ? null : Number(r.avg_stars),
      ratings: r.ratings,
      days_present: r.days_present,
      days_late: r.days_late,
      days_absent: r.days_absent,
      jobs_done: r.jobs_done,
    })),
    latest_training: latestTraining ? {
      topics: latestTraining.training_topics || [],
      note: latestTraining.training_note,
      rated_at: latestTraining.created_at,
    } : null,
  };
}

/**
 * A worker login just signed up or in: attach it to any record a manager made
 * for its phone number first. Never fails the sign-in — a missed link is retried
 * on the next one.
 */
async function linkWorkerAccount(user) {
  if (!user || user.role !== 'worker' || !user.phone) return [];
  try {
    return await repo.linkAccountByPhone(user.id, user.phone);
  } catch (err) {
    console.error('[workers] could not link worker login:', err.message);
    return [];
  }
}

/** May a subtask on this parcel go to this login? Only an active worker of the parcel. */
const isWorkerOnParcel = (userId, parcelId) => repo.isWorkerOnParcel(userId, parcelId);

module.exports = {
  linkWorkerAccount, isWorkerOnParcel, workerToPay, endAfterSettlement,
  registerWorker, listWorkers, updateWorker, removeWorker,
  directory, getMyProfile, updateMyProfile, regionTerms,
  checkIn, checkOut, overrideAttendance, recordAttendance,
  attendanceForDate, attendanceForMonth, wagesFor, periodWage, crewOf,
  rateWorker, listRatings, performance, arrivalStatus,
  GEOFENCE_TOLERANCE_METRES, WAGE_RULES,
};
