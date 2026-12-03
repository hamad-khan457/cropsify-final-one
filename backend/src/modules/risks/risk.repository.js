const { query } = require('../../config/database');

const RISK_COLUMNS = `id, parcel_id, source, risk_type, severity, detected_at, headline,
       detail, details, action_taken, task_id, assigned_to, status, resolved_at,
       resolved_by, resolution_note, dedupe_key, created_at`;

const prefixed = (cols, alias) => cols
  .split(/,\s*/).map((c) => c.trim()).filter(Boolean).map((c) => `${alias}.${c}`).join(', ');

/**
 * Log a risk, or return null if this one is already on the record.
 *
 * DO NOTHING rather than DO UPDATE: an agent that re-detects the same anomaly has
 * not found anything new, and overwriting would wipe the resolution somebody has
 * already recorded against it.
 */
async function record(risk) {
  const { rows } = await query(
    `INSERT INTO risk_log
       (parcel_id, source, risk_type, severity, headline, detail, details,
        action_taken, task_id, assigned_to, status, dedupe_key, detected_at)
     VALUES ($1,$2,$3,COALESCE($4,'medium'),$5,$6,COALESCE($7,'{}'::jsonb),$8,$9,$10,
             COALESCE($11,'open'),$12,COALESCE($13, NOW()))
     ON CONFLICT (parcel_id, dedupe_key) WHERE dedupe_key IS NOT NULL DO NOTHING
     RETURNING ${RISK_COLUMNS}`,
    [risk.parcelId, risk.source, risk.riskType, risk.severity ?? null, risk.headline,
     risk.detail ?? null, JSON.stringify(risk.details ?? {}), risk.actionTaken ?? null,
     risk.taskId ?? null, risk.assignedTo ?? null, risk.status ?? null,
     risk.dedupeKey ?? null, risk.detectedAt ?? null],
  );
  return rows[0] || null;
}

async function findById(id) {
  const { rows } = await query(`SELECT ${RISK_COLUMNS} FROM risk_log WHERE id = $1`, [id]);
  return rows[0] || null;
}

async function list(parcelIds, { parcelId, status, source, severity,
                                 limit = 50, offset = 0 } = {}) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT ${prefixed(RISK_COLUMNS, 'r')}, p.name AS parcel_name,
            u.full_name AS assigned_to_name, t.title AS task_title, t.status AS task_status
     FROM risk_log r
     JOIN parcels p    ON p.id = r.parcel_id
     LEFT JOIN users u ON u.id = r.assigned_to
     LEFT JOIN tasks t ON t.id = r.task_id
     WHERE r.parcel_id = ANY($1::uuid[])
       AND ($2::uuid IS NULL OR r.parcel_id = $2)
       AND ($3::text IS NULL OR r.status = $3)
       AND ($4::text IS NULL OR r.source = $4)
       AND ($5::text IS NULL OR r.severity = $5)
     ORDER BY
       -- Outstanding first, then most severe, then most recent.
       (r.status IN ('open','assigned')) DESC,
       CASE r.severity WHEN 'critical' THEN 1 WHEN 'high' THEN 2
                       WHEN 'medium' THEN 3 ELSE 4 END,
       r.detected_at DESC
     LIMIT $6 OFFSET $7`,
    [parcelIds, parcelId ?? null, status ?? null, source ?? null, severity ?? null,
     limit, offset],
  );
  return rows;
}

/**
 * Close an entry.
 *
 * Only the resolution fields are writable, and only from an unresolved state.
 * The detection itself — what was found, when, by which agent — is never
 * rewritten, which is what makes the log worth keeping.
 */
async function resolve(id, { status, userId, note }) {
  const { rows } = await query(
    `UPDATE risk_log
     SET status = $2, resolved_at = NOW(), resolved_by = $3, resolution_note = $4
     WHERE id = $1 AND status IN ('open','assigned')
     RETURNING ${RISK_COLUMNS}`,
    [id, status, userId, note ?? null],
  );
  return rows[0] || null;
}

/**
 * The newest still-open entry of this kind on the parcel. Agents ask before
 * filing, so a disease seen twice in a week is one problem with one task.
 */
async function findOpen(parcelId, source, riskType) {
  const { rows } = await query(
    `SELECT ${RISK_COLUMNS} FROM risk_log
     WHERE parcel_id = $1 AND source = $2 AND risk_type = $3
       AND status IN ('open','assigned')
     ORDER BY detected_at DESC LIMIT 1`,
    [parcelId, source, riskType],
  );
  return rows[0] || null;
}

/** Link a risk to the task raised for it, once that task exists. */
async function attachTask(id, taskId, assignedTo) {
  const { rows } = await query(
    `UPDATE risk_log
     SET task_id = $2, assigned_to = $3,
         status = CASE WHEN status = 'open' THEN 'assigned' ELSE status END
     WHERE id = $1
     RETURNING ${RISK_COLUMNS}`,
    [id, taskId, assignedTo ?? null],
  );
  return rows[0] || null;
}

/** Counts for the dashboard, in one pass. */
async function summary(parcelIds, { parcelId } = {}) {
  if (!parcelIds.length) return { open: 0, critical: 0, resolved: 0 };
  const { rows } = await query(
    `SELECT COUNT(*) FILTER (WHERE status IN ('open','assigned'))::int AS open,
            COUNT(*) FILTER (WHERE status IN ('open','assigned')
                             AND severity IN ('high','critical'))::int AS critical,
            COUNT(*) FILTER (WHERE status = 'resolved')::int AS resolved
     FROM risk_log
     WHERE parcel_id = ANY($1::uuid[]) AND ($2::uuid IS NULL OR parcel_id = $2)`,
    [parcelIds, parcelId ?? null],
  );
  return rows[0];
}

module.exports = { record, findById, findOpen, list, resolve, attachTask, summary, RISK_COLUMNS };
