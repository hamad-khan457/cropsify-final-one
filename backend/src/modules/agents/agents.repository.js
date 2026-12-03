/**
 * SQL for the four farm agents. Reads only, apart from satellite_verifications,
 * which the recovery agent owns; everything the agents *do* goes through the
 * owning module's service (risks, tasks, plans, notifications, satellite).
 */
const { query } = require('../../config/database');

/** A parcel's name and owner, for the agents' notifications and headlines. */
async function parcelBasics(parcelId) {
  const { rows } = await query(
    'SELECT id, name, owner_id FROM parcels WHERE id = $1',
    [parcelId],
  );
  return rows[0] || null;
}

/**
 * Parcels with a season running, which is what the irrigation and disease-watch
 * agents act on. `parcelIds` narrows a run — the tests pass their own, so an
 * agent never touches other farms in a shared database.
 */
async function parcelsWithActivePlan(parcelIds = null) {
  const { rows } = await query(
    `SELECT p.id, p.name, p.owner_id
     FROM parcels p
     WHERE p.is_active AND p.boundary IS NOT NULL
       AND EXISTS (SELECT 1 FROM seasonal_plans sp
                   WHERE sp.parcel_id = p.id AND sp.status = 'active')
       AND ($1::uuid[] IS NULL OR p.id = ANY($1::uuid[]))
     ORDER BY p.created_at`,
    [parcelIds],
  );
  return rows;
}

// ---------------------------------------------------------------------------
// Satellite recovery verification
// ---------------------------------------------------------------------------

/**
 * Satellite risks somebody closed as fixed and nobody has checked since.
 *
 * "Closed" is either the landowner resolving the entry, or approving the
 * investigation task while the entry stays open — the approval is the moment
 * the fix was accepted. A dismissed entry ("not a problem") is never checked.
 * Older than `maxAgeDays`, a verdict would be about a different stage of the crop.
 */
async function verificationCandidates({ maxAgeDays, parcelIds = null }) {
  const { rows } = await query(
    `SELECT r.id, r.parcel_id, r.status, r.headline, r.task_id, r.detected_at,
            COALESCE(r.resolved_at, t.approved_at) AS closed_at,
            p.name AS parcel_name, p.owner_id
     FROM risk_log r
     JOIN parcels p ON p.id = r.parcel_id
     LEFT JOIN tasks t ON t.id = r.task_id
     WHERE r.source = 'satellite'
       AND (r.status = 'resolved'
            OR (r.status IN ('open','assigned') AND t.status = 'approved'))
       AND COALESCE(r.resolved_at, t.approved_at) IS NOT NULL
       AND COALESCE(r.resolved_at, t.approved_at) > NOW() - make_interval(days => $1::int)
       AND EXISTS (SELECT 1 FROM satellite_zones z WHERE z.risk_id = r.id)
       AND NOT EXISTS (SELECT 1 FROM satellite_verifications v WHERE v.risk_id = r.id)
       AND ($2::uuid[] IS NULL OR r.parcel_id = ANY($2::uuid[]))
     ORDER BY closed_at`,
    [maxAgeDays, parcelIds],
  );
  return rows;
}

/**
 * The first clear pass over the parcel acquired after the day the risk was
 * closed. The day of closing itself does not count: a pass that morning saw the
 * field before the fix was claimed.
 */
async function firstUsableSceneAfter(parcelId, closedAt) {
  const { rows } = await query(
    `SELECT id, acquired_on FROM satellite_scenes
     WHERE parcel_id = $1 AND status = 'usable'
       AND acquired_on > ($2::timestamptz AT TIME ZONE 'Asia/Karachi')::date
     ORDER BY acquired_on ASC LIMIT 1`,
    [parcelId, closedAt],
  );
  return rows[0] || null;
}

/** The season in the ground on a given day, if any: verification needs a crop to read. */
async function planOn(parcelId, day) {
  const { rows } = await query(
    `SELECT id, crop_name, sowing_date::text AS sowing_date, harvest_date::text AS harvest_date
     FROM seasonal_plans
     WHERE parcel_id = $1 AND status IN ('active','completed')
       AND sowing_date <= $2::date AND (harvest_date IS NULL OR harvest_date >= $2::date)
     ORDER BY sowing_date DESC LIMIT 1`,
    [parcelId, day],
  );
  return rows[0] || null;
}

/**
 * NDVI over the flagged patch on a later pass, and over the rest of the parcel.
 *
 * The patch is every zone the risk gathered (a persisting patch joins its open
 * entry), unioned. Each stored pixel is [lon, lat, ndvi, ndmi] at its centre, and
 * a zone's outline is drawn from whole pixels, so "centre inside the outline" is
 * the same pixel set the zone was made from. The baseline is the zones' own mean
 * NDVI when they were flagged, weighted by their size.
 */
async function measurePatch(riskId, sceneId) {
  const { rows } = await query(
    `WITH patch AS (
       SELECT ST_Union(boundary) AS g,
              SUM(mean_ndvi * pixel_count) / NULLIF(SUM(pixel_count), 0) AS baseline
       FROM satellite_zones WHERE risk_id = $1
     ),
     px AS (
       SELECT (e->>2)::float AS ndvi,
              ST_Intersects(patch.g,
                ST_SetSRID(ST_MakePoint((e->>0)::float, (e->>1)::float), 4326)) AS inside
       FROM satellite_scenes s, patch, jsonb_array_elements(s.pixels) e
       WHERE s.id = $2 AND jsonb_typeof(e) = 'array'
     )
     SELECT (SELECT baseline FROM patch)::float AS baseline_ndvi,
            COUNT(*) FILTER (WHERE inside)::int AS patch_pixels,
            AVG(ndvi) FILTER (WHERE inside)::float AS patch_ndvi,
            COUNT(*) FILTER (WHERE NOT inside)::int AS rest_pixels,
            AVG(ndvi) FILTER (WHERE NOT inside)::float AS rest_ndvi
     FROM px`,
    [riskId, sceneId],
  );
  return rows[0];
}

/**
 * An open risk that already carries this patch again — the satellite job raised
 * a fresh one for a later pass, after the old entry was closed. The recovery
 * agent then points at it instead of sending the manager a second time.
 */
async function openRiskOverPatch(parcelId, riskId) {
  const { rows } = await query(
    `SELECT r.id, r.task_id
     FROM risk_log r
     JOIN satellite_zones z ON z.risk_id = r.id
     WHERE r.parcel_id = $1 AND r.id <> $2 AND r.status IN ('open','assigned')
       AND ST_Intersects(z.boundary,
             (SELECT ST_Union(boundary) FROM satellite_zones WHERE risk_id = $2))
     ORDER BY r.detected_at DESC LIMIT 1`,
    [parcelId, riskId],
  );
  return rows[0] || null;
}

/**
 * Record a verdict. ON CONFLICT DO NOTHING is the claim: a second run that
 * reaches the same risk gets null and does nothing.
 */
async function insertVerification(v) {
  const { rows } = await query(
    `INSERT INTO satellite_verifications
       (risk_id, parcel_id, scene_id, scene_date, outcome, reason,
        baseline_ndvi, patch_ndvi, rest_ndvi, patch_pixels, closed_at, follow_up_risk_id)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)
     ON CONFLICT (risk_id) DO NOTHING
     RETURNING id, risk_id, outcome`,
    [v.riskId, v.parcelId, v.sceneId ?? null, v.sceneDate ?? null, v.outcome, v.reason,
     v.baselineNdvi ?? null, v.patchNdvi ?? null, v.restNdvi ?? null, v.patchPixels ?? null,
     v.closedAt, v.followUpRiskId ?? null],
  );
  return rows[0] || null;
}

module.exports = {
  parcelBasics, parcelsWithActivePlan,
  verificationCandidates, firstUsableSceneAfter, planOn, measurePatch, openRiskOverPatch,
  insertVerification,
};
