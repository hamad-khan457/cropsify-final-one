const { query } = require('../../config/database');

const WORKER_COLUMNS = `id, parcel_id, registered_by, user_id, full_name, phone, skill,
       daily_wage_pkr, late_deduction_pct, shift_start, is_active, created_at, updated_at`;

// check_in_point is omitted: derived from the lat/lng already here, and it would
// reach a client as unreadable WKB hex.
const ATTENDANCE_COLUMNS = `id, worker_id, parcel_id, work_date, check_in_at, check_out_at,
       status, check_in_lat, check_in_lng, is_within_geofence, distance_m, auto_checkout,
       override_by, override_reason, override_at, recorded_offline, check_in_received_at,
       check_out_received_at, created_at, updated_at`;

const prefixed = (cols, alias) => cols
  .split(/,\s*/).map((c) => c.trim()).filter(Boolean).map((c) => `${alias}.${c}`).join(', ');

// ---------------------------------------------------------------------------
// Workers
// ---------------------------------------------------------------------------

async function createWorker({ parcelId, registeredBy, userId, fullName, phone, skill,
                              dailyWagePkr, lateDeductionPct, shiftStart }) {
  const { rows } = await query(
    `INSERT INTO workers (parcel_id, registered_by, user_id, full_name, phone, skill,
                          daily_wage_pkr, late_deduction_pct, shift_start)
     -- $9 is explicitly cast: an untyped parameter beside an untyped literal
     -- makes COALESCE resolve to text, which the time column then refuses.
     VALUES ($1,$2,$3,$4,$5,$6,$7,COALESCE($8,25),COALESCE($9::time,'08:00'::time))
     RETURNING ${WORKER_COLUMNS}`,
    [parcelId, registeredBy, userId ?? null, fullName, phone ?? null, skill ?? null,
     dailyWagePkr, lateDeductionPct ?? null, shiftStart ?? null],
  );
  return rows[0];
}

async function findWorkerById(id) {
  const { rows } = await query(`SELECT ${WORKER_COLUMNS} FROM workers WHERE id = $1`, [id]);
  return rows[0] || null;
}

/**
 * An active worker login with this phone number, compared digits-only so
 * "0300-1234567" and "03001234567" are the same person. `users.phone` is unique,
 * so there is at most one.
 */
async function findWorkerAccountByPhone(phone) {
  const digits = String(phone || '').replace(/\D/g, '');
  if (!digits) return null;
  const { rows } = await query(
    `SELECT id FROM users
     WHERE role = 'worker' AND is_active
       AND regexp_replace(phone, '[^0-9]', '', 'g') = $1`,
    [digits],
  );
  return rows[0] || null;
}

/** The live worker record for a signed-in worker, so they can check themselves in. */
/** Is this login an active worker on the parcel — someone a subtask may go to? */
async function isWorkerOnParcel(userId, parcelId) {
  const { rows } = await query(
    'SELECT 1 FROM workers WHERE user_id = $1 AND parcel_id = $2 AND is_active LIMIT 1',
    [userId, parcelId],
  );
  return rows.length > 0;
}

/**
 * Link a worker login to the records a manager made for its phone number before
 * the worker had an account. Registration links only an account that already
 * exists, so without this a worker who signs up afterwards is never reachable.
 * Skips a parcel where this login already has a record (one per parcel).
 */
async function linkAccountByPhone(userId, phone) {
  const digits = String(phone || '').replace(/\D/g, '');
  if (!digits) return [];
  const { rows } = await query(
    `UPDATE workers w SET user_id = $1, updated_at = NOW()
     WHERE w.user_id IS NULL AND w.is_active
       AND regexp_replace(w.phone, '[^0-9]', '', 'g') = $2
       AND NOT EXISTS (SELECT 1 FROM workers x
                       WHERE x.parcel_id = w.parcel_id AND x.user_id = $1 AND x.is_active)
     RETURNING w.id, w.parcel_id`,
    [userId, digits],
  );
  return rows;
}

async function findWorkerByUser(userId, parcelId) {
  const { rows } = await query(
    `SELECT ${WORKER_COLUMNS} FROM workers
     WHERE user_id = $1 AND is_active AND ($2::uuid IS NULL OR parcel_id = $2)
     ORDER BY created_at DESC`,
    [userId, parcelId ?? null],
  );
  return rows;
}

/**
 * Workers with today's attendance and their running month, for the manager's list.
 * `ownerUserId` narrows it to one login's own records — how a worker sees themselves.
 */
async function listWorkers(parcelIds, { parcelId, workDate, ownerUserId } = {}) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT ${prefixed(WORKER_COLUMNS, 'w')}, p.name AS parcel_name,
            a.status AS today_status, a.check_in_at AS today_check_in,
            a.check_out_at AS today_check_out,
            a.is_within_geofence AS today_within_geofence,
            COALESCE(a.recorded_offline, FALSE) AS today_recorded_offline,
            (SELECT ROUND(AVG(stars)::numeric, 1) FROM worker_ratings r WHERE r.worker_id = w.id)
              AS avg_rating,
            (SELECT COUNT(*)::int FROM attendance x
              WHERE x.worker_id = w.id
                AND date_trunc('month', x.work_date) = date_trunc('month', COALESCE($3::date, CURRENT_DATE))
                AND x.status IN ('present','late')) AS days_present_this_month
     FROM workers w
     JOIN parcels p ON p.id = w.parcel_id
     LEFT JOIN attendance a
       ON a.worker_id = w.id AND a.work_date = COALESCE($3::date, CURRENT_DATE)
     WHERE w.parcel_id = ANY($1::uuid[]) AND w.is_active
       AND ($2::uuid IS NULL OR w.parcel_id = $2)
       AND ($4::uuid IS NULL OR w.user_id = $4)
     ORDER BY w.full_name`,
    [parcelIds, parcelId ?? null, workDate ?? null, ownerUserId ?? null],
  );
  return rows;
}

async function updateWorker(id, { fullName, phone, skill, dailyWagePkr, lateDeductionPct,
                                  shiftStart, userId }) {
  const { rows } = await query(
    `UPDATE workers SET
       full_name          = COALESCE($2, full_name),
       phone              = COALESCE($3, phone),
       skill              = COALESCE($4, skill),
       daily_wage_pkr     = COALESCE($5, daily_wage_pkr),
       late_deduction_pct = COALESCE($6, late_deduction_pct),
       shift_start        = COALESCE($7::time, shift_start),
       user_id            = COALESCE($8, user_id),
       updated_at         = NOW()
     WHERE id = $1 AND is_active
     RETURNING ${WORKER_COLUMNS}`,
    [id, fullName ?? null, phone ?? null, skill ?? null, dailyWagePkr ?? null,
     lateDeductionPct ?? null, shiftStart ?? null, userId ?? null],
  );
  return rows[0] || null;
}

async function deactivateWorker(id) {
  const { rows } = await query(
    `UPDATE workers SET is_active = FALSE, updated_at = NOW()
     WHERE id = $1 AND is_active RETURNING id`,
    [id],
  );
  return rows[0] || null;
}

// ---------------------------------------------------------------------------
// Worker profiles and the hiring directory
// ---------------------------------------------------------------------------

const PROFILE_COLUMNS = 'user_id, location, skills, years_experience, is_available, updated_at';

async function getProfile(userId) {
  const { rows } = await query(
    `SELECT ${PROFILE_COLUMNS} FROM worker_profiles WHERE user_id = $1`, [userId]);
  return rows[0] || null;
}

/** A field left out is kept; an empty location clears it. */
async function upsertProfile(userId, { location, skills, yearsExperience, isAvailable }) {
  const { rows } = await query(
    `INSERT INTO worker_profiles (user_id, location, skills, years_experience, is_available)
     VALUES ($1, NULLIF($3, ''), COALESCE($4::text[], '{}'), $5, COALESCE($6, TRUE))
     ON CONFLICT (user_id) DO UPDATE SET
       location         = CASE WHEN $2 THEN NULLIF($3, '') ELSE worker_profiles.location END,
       skills           = COALESCE($4::text[], worker_profiles.skills),
       years_experience = COALESCE($5, worker_profiles.years_experience),
       is_available     = COALESCE($6, worker_profiles.is_available),
       updated_at       = NOW()
     RETURNING ${PROFILE_COLUMNS}`,
    [userId, location !== undefined, location ?? null, skills ?? null, yearsExperience ?? null,
     isAvailable ?? null],
  );
  return rows[0];
}

/**
 * The place names that make up a manager's region: their own stated location
 * and the location of every parcel they run.
 */
async function regionPlaces(managerId) {
  const { rows } = await query(
    `SELECT location FROM manager_profiles WHERE user_id = $1 AND location IS NOT NULL
     UNION
     SELECT p.location FROM parcels p
     JOIN parcel_managers pm ON pm.parcel_id = p.id AND pm.is_active
     WHERE pm.manager_id = $1 AND p.is_active AND p.location IS NOT NULL`,
    [managerId],
  );
  return rows.map((r) => r.location);
}

/**
 * Worker accounts a manager could take on (FR1.28).
 *
 * `regionTerms` narrows the list to workers whose stated location names one of
 * the manager's places; `q` searches everyone instead — by name, area or skill,
 * and by phone only when typed in full, so a few digits cannot list numbers.
 * `hired_parcels` names which of the caller's own parcels each one is already
 * on, the way the landowner's manager list marks "Hired".
 */
async function directory({ parcelIds, regionTerms, q, limit = 30, offset = 0 }) {
  const { rows } = await query(
    `SELECT u.id, u.full_name, u.photo_id,
            wp.location, COALESCE(wp.skills, '{}') AS skills, wp.years_experience,
            COALESCE(wp.is_available, TRUE) AS is_available,
            (SELECT ROUND(AVG(r.stars)::numeric, 1) FROM worker_ratings r
              JOIN workers x ON x.id = r.worker_id WHERE x.user_id = u.id) AS avg_rating,
            (SELECT COUNT(*)::int FROM worker_ratings r
              JOIN workers x ON x.id = r.worker_id WHERE x.user_id = u.id) AS rating_count,
            (SELECT COUNT(*)::int FROM workers x WHERE x.user_id = u.id AND x.is_active)
              AS active_farms,
            COALESCE((SELECT array_agg(p.name ORDER BY p.name) FROM workers x
                       JOIN parcels p ON p.id = x.parcel_id
                      WHERE x.user_id = u.id AND x.is_active
                        AND x.parcel_id = ANY($1::uuid[])), '{}') AS hired_parcels,
            COALESCE(wp.location IS NOT NULL AND EXISTS (
              SELECT 1 FROM unnest($2::text[]) t WHERE wp.location ILIKE '%' || t || '%'),
              FALSE) AS in_region
     FROM users u
     LEFT JOIN worker_profiles wp ON wp.user_id = u.id
     WHERE u.role = 'worker' AND u.is_active AND u.is_verified
       AND (
         ($3::text IS NULL AND COALESCE(wp.is_available, TRUE) AND EXISTS (
            SELECT 1 FROM unnest($2::text[]) t WHERE wp.location ILIKE '%' || t || '%'))
         OR ($3::text IS NOT NULL AND (
            u.full_name ILIKE '%' || $3 || '%'
            OR wp.location ILIKE '%' || $3 || '%'
            OR EXISTS (SELECT 1 FROM unnest(COALESCE(wp.skills, '{}')) s
                       WHERE s ILIKE '%' || $3 || '%')
            OR (length($4) >= 11 AND regexp_replace(u.phone, '[^0-9]', '', 'g') = $4)))
       )
     ORDER BY is_available DESC, in_region DESC, avg_rating DESC NULLS LAST, u.full_name
     LIMIT $5 OFFSET $6`,
    [parcelIds, regionTerms, q ?? null, String(q || '').replace(/\D/g, ''), limit, offset],
  );
  return rows;
}

/** The account a manager is hiring from the directory: name and phone come from here. */
async function findWorkerAccount(userId) {
  const { rows } = await query(
    `SELECT u.id, u.role, u.is_active, u.full_name, u.phone,
            COALESCE(wp.is_available, TRUE) AS is_available
     FROM users u LEFT JOIN worker_profiles wp ON wp.user_id = u.id
     WHERE u.id = $1`,
    [userId],
  );
  return rows[0] || null;
}

// ---------------------------------------------------------------------------
// Attendance
// ---------------------------------------------------------------------------

/**
 * Record a check-in, with the geofence decided by PostGIS against the parcel's
 * own polygon (ER19/ER20).
 *
 * The verdict is computed in SQL rather than in JS so the boundary never has to
 * leave the database. `is_within_geofence` is NULL when the parcel has no
 * boundary drawn: not checked is not the same as failed.
 *
 * ON CONFLICT makes a second check-in on the same day an update, not a second
 * day's pay — but it deliberately leaves `check_in_at` alone, so the first
 * arrival of the day is the one that counts.
 */
/**
 * `occurredAt` (a Date) is set only for a check-in queued offline: it becomes the
 * check-in time and decides the work date, the record is marked
 * recorded_offline, and the server's receive time is kept beside it. Live
 * check-ins pass null and are stamped NOW() as before.
 */
async function checkIn({ workerId, parcelId, lat, lng, status, toleranceMetres, occurredAt = null }) {
  const { rows } = await query(
    `WITH fence AS (
       SELECT boundary,
              CASE WHEN boundary IS NULL OR $3::float8 IS NULL THEN NULL
                   ELSE ST_DWithin(boundary::geography,
                                   ST_SetSRID(ST_MakePoint($4, $3), 4326)::geography,
                                   $6::float8) END AS within,
              CASE WHEN boundary IS NULL OR $3::float8 IS NULL THEN NULL
                   ELSE ROUND(ST_Distance(boundary::geography,
                                          ST_SetSRID(ST_MakePoint($4, $3), 4326)::geography)::numeric, 1)
              END AS distance
       FROM parcels WHERE id = $2
     )
     INSERT INTO attendance
       (worker_id, parcel_id, work_date, check_in_at, status,
        check_in_lat, check_in_lng, check_in_point, is_within_geofence, distance_m,
        recorded_offline, check_in_received_at)
     SELECT $1, $2, COALESCE($7::timestamptz, NOW())::date, COALESCE($7::timestamptz, NOW()), $5, $3, $4,
            CASE WHEN $3::float8 IS NULL OR $4::float8 IS NULL THEN NULL
                 ELSE ST_SetSRID(ST_MakePoint($4, $3), 4326) END,
            fence.within, fence.distance,
            $7::timestamptz IS NOT NULL, NOW()
     FROM fence
     ON CONFLICT (worker_id, work_date) DO UPDATE SET
       -- The first check-in of the day stands; a later one only fills a gap.
       check_in_at        = COALESCE(attendance.check_in_at, EXCLUDED.check_in_at),
       status             = CASE WHEN attendance.check_in_at IS NULL
                                 THEN EXCLUDED.status ELSE attendance.status END,
       check_in_lat       = COALESCE(attendance.check_in_lat, EXCLUDED.check_in_lat),
       check_in_lng       = COALESCE(attendance.check_in_lng, EXCLUDED.check_in_lng),
       check_in_point     = COALESCE(attendance.check_in_point, EXCLUDED.check_in_point),
       is_within_geofence = COALESCE(attendance.is_within_geofence, EXCLUDED.is_within_geofence),
       distance_m         = COALESCE(attendance.distance_m, EXCLUDED.distance_m),
       recorded_offline   = CASE WHEN attendance.check_in_at IS NULL
                                 THEN EXCLUDED.recorded_offline ELSE attendance.recorded_offline END,
       check_in_received_at = COALESCE(attendance.check_in_received_at, EXCLUDED.check_in_received_at),
       updated_at         = NOW()
     RETURNING ${ATTENDANCE_COLUMNS}`,
    [workerId, parcelId, lat ?? null, lng ?? null, status, toleranceMetres, occurredAt],
  );
  return rows[0];
}

/**
 * Close today's record — or, for a check-out queued offline (`occurredAt`), the
 * record of the day it happened, at that time, never before the check-in.
 */
async function checkOut(workerId, { auto = false, occurredAt = null } = {}) {
  const { rows } = await query(
    `UPDATE attendance
     SET check_out_at = COALESCE($3::timestamptz, NOW()), auto_checkout = $2,
         check_out_received_at = NOW(),
         recorded_offline = recorded_offline OR $3::timestamptz IS NOT NULL,
         updated_at = NOW()
     WHERE worker_id = $1 AND work_date = COALESCE($3::timestamptz, NOW())::date
       AND check_out_at IS NULL
       AND (check_in_at IS NULL OR check_in_at <= COALESCE($3::timestamptz, NOW()))
     RETURNING ${ATTENDANCE_COLUMNS}`,
    [workerId, auto, occurredAt],
  );
  return rows[0] || null;
}

async function findAttendanceById(id) {
  const { rows } = await query(
    `SELECT ${prefixed(ATTENDANCE_COLUMNS, 'a')}, w.full_name, w.daily_wage_pkr,
            w.late_deduction_pct
     FROM attendance a JOIN workers w ON w.id = a.worker_id
     WHERE a.id = $1`,
    [id],
  );
  return rows[0] || null;
}

/** FR1.30: an override is always attributable and always carries a reason. */
async function overrideAttendance(id, { status, reason, actorId }) {
  const { rows } = await query(
    `UPDATE attendance
     SET status = COALESCE($2, status), override_by = $4, override_reason = $3,
         override_at = NOW(), updated_at = NOW()
     WHERE id = $1
     RETURNING ${ATTENDANCE_COLUMNS}`,
    [id, status ?? null, reason, actorId],
  );
  return rows[0] || null;
}

/** Create or replace a day's record outright — the manager marking someone absent. */
async function upsertAttendance({ workerId, parcelId, workDate, status, reason, actorId }) {
  const { rows } = await query(
    `INSERT INTO attendance (worker_id, parcel_id, work_date, status,
                             override_by, override_reason, override_at)
     VALUES ($1,$2,$3,$4,$6,$5,NOW())
     ON CONFLICT (worker_id, work_date) DO UPDATE SET
       status = EXCLUDED.status, override_by = EXCLUDED.override_by,
       override_reason = EXCLUDED.override_reason, override_at = NOW(), updated_at = NOW()
     RETURNING ${ATTENDANCE_COLUMNS}`,
    [workerId, parcelId, workDate, status, reason, actorId],
  );
  return rows[0];
}

/** The manager's daily board (FR1.29). */
async function attendanceForDate(parcelIds, { parcelId, workDate }) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT ${prefixed(ATTENDANCE_COLUMNS, 'a')}, w.full_name, w.skill, w.daily_wage_pkr
     FROM attendance a
     JOIN workers w ON w.id = a.worker_id
     WHERE a.parcel_id = ANY($1::uuid[])
       AND ($2::uuid IS NULL OR a.parcel_id = $2)
       AND a.work_date = COALESCE($3::date, CURRENT_DATE)
     ORDER BY w.full_name`,
    [parcelIds, parcelId ?? null, workDate ?? null],
  );
  return rows;
}

/** One worker's month, for the calendar view (FR1.31, FR1.41). */
async function attendanceForMonth(workerId, month) {
  const { rows } = await query(
    `SELECT ${ATTENDANCE_COLUMNS}
     FROM attendance
     WHERE worker_id = $1
       AND date_trunc('month', work_date) = date_trunc('month', $2::date)
     ORDER BY work_date`,
    [workerId, month],
  );
  return rows;
}

/** Day counts by status for a month — the input to the wage calculation. */
async function monthlyTotals(workerId, month) {
  const { rows } = await query(
    `SELECT COUNT(*) FILTER (WHERE status = 'present')::int AS present,
            COUNT(*) FILTER (WHERE status = 'late')::int    AS late,
            COUNT(*) FILTER (WHERE status = 'absent')::int  AS absent,
            COUNT(*) FILTER (WHERE status = 'leave')::int   AS leave,
            COUNT(*) FILTER (WHERE is_within_geofence IS FALSE)::int AS location_mismatch
     FROM attendance
     WHERE worker_id = $1
       AND date_trunc('month', work_date) = date_trunc('month', $2::date)`,
    [workerId, month],
  );
  return rows[0];
}

/** Day counts by status between two dates, inclusive — a wage request's period. */
async function periodTotals(workerId, from, to) {
  const { rows } = await query(
    `SELECT COUNT(*) FILTER (WHERE status = 'present')::int AS present,
            COUNT(*) FILTER (WHERE status = 'late')::int    AS late,
            COUNT(*) FILTER (WHERE status = 'absent')::int  AS absent,
            COUNT(*) FILTER (WHERE status = 'leave')::int   AS leave,
            COUNT(*) FILTER (WHERE is_within_geofence IS FALSE)::int AS location_mismatch
     FROM attendance
     WHERE worker_id = $1 AND work_date BETWEEN $2::date AND $3::date`,
    [workerId, from, to],
  );
  return rows[0];
}

/** ER21: today's check-ins nobody closed. */
async function findOpenCheckIns() {
  const { rows } = await query(
    `SELECT ${prefixed(ATTENDANCE_COLUMNS, 'a')}, w.user_id, w.full_name
     FROM attendance a JOIN workers w ON w.id = a.worker_id
     WHERE a.work_date = CURRENT_DATE AND a.check_in_at IS NOT NULL AND a.check_out_at IS NULL`,
  );
  return rows;
}

// ---------------------------------------------------------------------------
// Ratings
// ---------------------------------------------------------------------------

async function rateWorker({ workerId, managerId, stars, feedback, trainingTopics, trainingNote }) {
  const { rows } = await query(
    `INSERT INTO worker_ratings (worker_id, manager_id, stars, feedback, training_topics, training_note)
     VALUES ($1,$2,$3,$4,$5,$6)
     RETURNING id, worker_id, manager_id, stars, feedback, training_topics, training_note, created_at`,
    [workerId, managerId, stars, feedback, trainingTopics || [], trainingNote || null],
  );
  return rows[0];
}

/**
 * The worker's last `months` calendar months, oldest first (M1 FE-7): ratings,
 * attendance by status, and jobs finished. Every month appears, even an empty one,
 * so a trend line has no gaps that look like improvement.
 */
async function monthlyPerformance(workerId, months) {
  const { rows } = await query(
    `WITH m AS (
       SELECT generate_series(date_trunc('month', CURRENT_DATE) - (($2::int - 1) * INTERVAL '1 month'),
                              date_trunc('month', CURRENT_DATE), INTERVAL '1 month')::date AS month
     ), w AS (SELECT id, user_id FROM workers WHERE id = $1)
     SELECT to_char(m.month, 'YYYY-MM') AS month,
            (SELECT ROUND(AVG(r.stars)::numeric, 2) FROM worker_ratings r
              WHERE r.worker_id = $1 AND date_trunc('month', r.created_at)::date = m.month) AS avg_stars,
            (SELECT COUNT(*)::int FROM worker_ratings r
              WHERE r.worker_id = $1 AND date_trunc('month', r.created_at)::date = m.month) AS ratings,
            (SELECT COUNT(*)::int FROM attendance a WHERE a.worker_id = $1 AND a.status = 'present'
              AND date_trunc('month', a.work_date)::date = m.month) AS days_present,
            (SELECT COUNT(*)::int FROM attendance a WHERE a.worker_id = $1 AND a.status = 'late'
              AND date_trunc('month', a.work_date)::date = m.month) AS days_late,
            (SELECT COUNT(*)::int FROM attendance a WHERE a.worker_id = $1 AND a.status = 'absent'
              AND date_trunc('month', a.work_date)::date = m.month) AS days_absent,
            (SELECT COUNT(*)::int FROM subtasks s, w
              WHERE w.user_id IS NOT NULL AND s.assigned_worker_id = w.user_id AND s.is_done
                AND date_trunc('month', s.done_at)::date = m.month) AS jobs_done
     FROM m ORDER BY m.month`,
    [workerId, months],
  );
  return rows;
}

async function listWorkerRatings(workerId) {
  const { rows } = await query(
    // The stars stand; a comment a moderator hid is withheld (FE-2).
    `SELECT id, worker_id, manager_id, stars,
            CASE WHEN hidden_at IS NULL THEN feedback END AS feedback,
            training_topics, training_note, hidden_at, created_at
     FROM worker_ratings WHERE worker_id = $1 ORDER BY created_at DESC`,
    [workerId],
  );
  return rows;
}

module.exports = {
  monthlyPerformance,
  findWorkerAccountByPhone, isWorkerOnParcel, linkAccountByPhone,
  getProfile, upsertProfile, regionPlaces, directory, findWorkerAccount,
  createWorker, findWorkerById, findWorkerByUser, listWorkers, updateWorker, deactivateWorker,
  checkIn, checkOut, findAttendanceById, overrideAttendance, upsertAttendance,
  attendanceForDate, attendanceForMonth, monthlyTotals, periodTotals, findOpenCheckIns,
  rateWorker, listWorkerRatings,
  WORKER_COLUMNS, ATTENDANCE_COLUMNS,
};
