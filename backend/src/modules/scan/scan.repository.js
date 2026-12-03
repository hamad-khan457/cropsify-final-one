const { query } = require('../../config/database');

const SCAN_COLUMNS = `id, user_id, parcel_id, crop, disease, raw_label, confidence, status, top5, created_at`;

const TREATMENT_COLUMNS = `id, scan_id, parcel_id, applied_by, applied_at, method, product,
       dose_text, notes, task_id`;

const FOLLOWUP_COLUMNS = `id, treatment_id, follow_up_scan_id, effectiveness, photo_id, notes,
       rated_by, rated_at`;

async function create({ userId, parcelId, crop, disease, rawLabel, confidence, status, top5, taskId }) {
  const { rows } = await query(
    `INSERT INTO scans (user_id, parcel_id, crop, disease, raw_label, confidence, status, top5, task_id)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)
     RETURNING ${SCAN_COLUMNS}`,
    [userId, parcelId || null, crop || null, disease, rawLabel, confidence, status,
     JSON.stringify(top5 || []), taskId || null],
  );
  return rows[0];
}

// pg returns DECIMAL columns as strings — coerce back to a number for JSON consumers.
function _mapRow(row) {
  return row && { ...row, confidence: parseFloat(row.confidence) };
}

/**
 * The treatment chain for each scan, oldest first: what was applied, then how
 * each follow-up rated it. Subqueries rather than joins, so one scan with two
 * treatments and three ratings is still one row.
 */
const TREATMENTS_JSON = `
  COALESCE((
    SELECT json_agg(json_build_object(
             'id', t.id, 'scan_id', t.scan_id, 'parcel_id', t.parcel_id,
             'applied_by', t.applied_by, 'applied_by_name', ua.full_name,
             'applied_at', t.applied_at, 'method', t.method, 'product', t.product,
             'dose_text', t.dose_text, 'notes', t.notes, 'task_id', t.task_id,
             'rescan_task_id', rr.task_id,
             'followups', COALESCE((
               SELECT json_agg(json_build_object(
                        'id', f.id, 'treatment_id', f.treatment_id,
                        'follow_up_scan_id', f.follow_up_scan_id,
                        'effectiveness', f.effectiveness, 'photo_id', f.photo_id,
                        'notes', f.notes, 'rated_by', f.rated_by,
                        'rated_by_name', uf.full_name, 'rated_at', f.rated_at)
                      ORDER BY f.rated_at, f.id)
               FROM scan_followups f
               LEFT JOIN users uf ON uf.id = f.rated_by
               WHERE f.treatment_id = t.id), '[]'::json))
           ORDER BY t.applied_at, t.id)
    FROM scan_treatments t
    LEFT JOIN users ua ON ua.id = t.applied_by
    LEFT JOIN scan_rescan_requests rr ON rr.treatment_id = t.id
    WHERE t.scan_id = s.id), '[]'::json) AS treatments`;

async function findAllByUser(userId) {
  const { rows } = await query(
    `SELECT s.id, s.parcel_id, s.crop, s.disease, s.raw_label, s.confidence, s.status,
            s.top5, s.created_at, ${TREATMENTS_JSON}
     FROM scans s WHERE s.user_id = $1
     ORDER BY s.created_at DESC`,
    [userId],
  );
  return rows.map(_mapRow);
}

/** Every scan filed against a parcel, by anyone — the parcel's own record. */
async function findAllByParcel(parcelId) {
  const { rows } = await query(
    `SELECT s.id, s.parcel_id, s.crop, s.disease, s.raw_label, s.confidence, s.status,
            s.top5, s.created_at, s.user_id, u.full_name AS scanned_by_name, ${TREATMENTS_JSON}
     FROM scans s
     LEFT JOIN users u ON u.id = s.user_id
     WHERE s.parcel_id = $1
     ORDER BY s.created_at DESC`,
    [parcelId],
  );
  return rows.map(_mapRow);
}

/** One scan with its treatment chain. No ownership filter — the service decides. */
async function findByIdDetailed(id) {
  const { rows } = await query(
    `SELECT s.id, s.user_id, s.parcel_id, s.crop, s.disease, s.raw_label, s.confidence,
            s.status, s.top5, s.created_at, ${TREATMENTS_JSON}
     FROM scans s WHERE s.id = $1`,
    [id],
  );
  return _mapRow(rows[0]) || null;
}

async function findById(id) {
  const { rows } = await query(`SELECT ${SCAN_COLUMNS} FROM scans WHERE id = $1`, [id]);
  return _mapRow(rows[0]) || null;
}

// ---------------------------------------------------------------------------
// Treatments and follow-ups (append-only: there is no update or delete here)
// ---------------------------------------------------------------------------

async function createTreatment({ scanId, parcelId, appliedBy, method, product, doseText, notes, taskId }) {
  const { rows } = await query(
    `INSERT INTO scan_treatments (scan_id, parcel_id, applied_by, method, product, dose_text, notes, task_id)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8)
     RETURNING ${TREATMENT_COLUMNS}`,
    [scanId, parcelId, appliedBy, method, product ?? null, doseText ?? null, notes ?? null, taskId ?? null],
  );
  return rows[0];
}

async function findTreatmentById(id) {
  const { rows } = await query(`SELECT ${TREATMENT_COLUMNS} FROM scan_treatments WHERE id = $1`, [id]);
  return rows[0] || null;
}

async function createFollowUp({ treatmentId, followUpScanId, effectiveness, photoId, notes, ratedBy }) {
  const { rows } = await query(
    `INSERT INTO scan_followups (treatment_id, follow_up_scan_id, effectiveness, photo_id, notes, rated_by)
     VALUES ($1,$2,$3,$4,$5,$6)
     RETURNING ${FOLLOWUP_COLUMNS}`,
    [treatmentId, followUpScanId ?? null, effectiveness, photoId ?? null, notes ?? null, ratedBy],
  );
  return rows[0];
}

/** Parcels a treatment photo hangs off, for the attachment read rule. */
async function parcelsForTreatmentPhoto(attachmentId) {
  const { rows } = await query(
    `SELECT DISTINCT t.parcel_id
     FROM scan_followups f JOIN scan_treatments t ON t.id = f.treatment_id
     WHERE f.photo_id = $1`,
    [attachmentId],
  );
  return rows.map((r) => r.parcel_id);
}

// ---------------------------------------------------------------------------
// History for insights and prevention
// ---------------------------------------------------------------------------

/**
 * Every scan on the given parcels, oldest first, with what the service needs to
 * place it in a season. Healthy and low-confidence scans are included: they still
 * show the parcel was looked at that season, which is the denominator.
 */
async function scansForParcels(parcelIds) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT s.id, s.parcel_id, p.name AS parcel_name, p.active_crop, s.crop, s.disease,
            s.raw_label, s.confidence, s.status, s.created_at
     FROM scans s JOIN parcels p ON p.id = s.parcel_id
     WHERE s.parcel_id = ANY($1::uuid[])
     ORDER BY s.created_at, s.id`,
    [parcelIds],
  );
  return rows.map(_mapRow);
}

// ---------------------------------------------------------------------------
// The re-scan job
// ---------------------------------------------------------------------------

/**
 * Treatments old enough to check on, with no follow-up and no re-scan task yet.
 * Older than `maxDays` they are left alone: a reminder about a spray from last
 * season helps nobody.
 */
async function findTreatmentsDueRescan({ minDays, maxDays, now = new Date() }) {
  const { rows } = await query(
    `SELECT t.id, t.scan_id, t.parcel_id, t.applied_at, t.method, t.product, t.task_id,
            s.disease, s.crop, p.name AS parcel_name
     FROM scan_treatments t
     JOIN scans s   ON s.id = t.scan_id
     JOIN parcels p ON p.id = t.parcel_id AND p.is_active
     WHERE t.applied_at <= $1::timestamptz - make_interval(days => $2)
       AND t.applied_at >  $1::timestamptz - make_interval(days => $3)
       AND NOT EXISTS (SELECT 1 FROM scan_followups f WHERE f.treatment_id = t.id)
       AND NOT EXISTS (SELECT 1 FROM scan_rescan_requests r WHERE r.treatment_id = t.id)
     ORDER BY t.applied_at`,
    [now, minDays, maxDays],
  );
  return rows;
}

/** Claim a treatment for a re-scan task. False when another run got there first. */
async function claimRescan(treatmentId) {
  const { rows } = await query(
    `INSERT INTO scan_rescan_requests (treatment_id) VALUES ($1)
     ON CONFLICT (treatment_id) DO NOTHING RETURNING treatment_id`,
    [treatmentId],
  );
  return rows.length > 0;
}

function setRescanTask(treatmentId, taskId) {
  return query('UPDATE scan_rescan_requests SET task_id = $2 WHERE treatment_id = $1', [treatmentId, taskId]);
}

/** Give a claim back when raising the task failed, so the next run retries. */
function releaseRescan(treatmentId) {
  return query('DELETE FROM scan_rescan_requests WHERE treatment_id = $1 AND task_id IS NULL', [treatmentId]);
}

module.exports = {
  create,
  findAllByUser,
  findAllByParcel,
  findByIdDetailed,
  findById,
  createTreatment,
  findTreatmentById,
  createFollowUp,
  parcelsForTreatmentPhoto,
  scansForParcels,
  findTreatmentsDueRescan,
  claimRescan,
  setRescanTask,
  releaseRescan,
};
