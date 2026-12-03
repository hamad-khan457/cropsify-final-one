const { query } = require('../../config/database');

// Never `pixels` by default — it is thousands of tuples, and every list and
// history query would drag it along for nothing.
const SCENE_COLUMNS = `id, parcel_id, acquired_on, acquired_at, image_ids, status, cloud_pct,
       pixel_size_m, pixel_count, ndvi_mean, ndvi_min, ndvi_max, ndmi_mean, stressed_pct,
       edge_trim_m, fetched_at`;

// `boundary` and `centroid` go out as GeoJSON and plain numbers, never as the
// raw geometry column (which pg would hand a client as WKB hex).
const ZONE_COLUMNS = `z.id, z.parcel_id, z.scene_id, z.zone_no,
       ST_AsGeoJSON(z.boundary, 6)::json AS boundary,
       ST_Y(z.centroid) AS lat, ST_X(z.centroid) AS lng,
       z.area_ha, z.pixel_count, z.mean_ndvi, z.mean_ndmi, z.prev_mean_ndvi,
       z.prev_acquired_on, z.ndvi_drop_pct, z.rest_mean_ndvi, z.severity, z.likely_cause,
       z.cause_explanation, z.confirmed, z.confirmation, z.model_version, z.risk_id, z.created_at`;

// What the app needs to show the "Investigation Task ✓" badge (FR3.4) and the
// action taken (FR3.3) without a second round trip per zone.
const ZONE_RISK_JOIN = `
     LEFT JOIN risk_log r ON r.id = z.risk_id
     LEFT JOIN tasks t    ON t.id = r.task_id
     LEFT JOIN users u    ON u.id = r.assigned_to`;
const ZONE_RISK_COLUMNS = `r.status AS risk_status, r.action_taken, r.task_id,
       t.title AS task_title, t.status AS task_status, u.full_name AS assigned_to_name`;

// ---------------------------------------------------------------------------
// Job side
// ---------------------------------------------------------------------------

/**
 * Strategy steps 1 and 2, in SQL because PostGIS owns the geometry.
 *
 * Step 1: the parcel's boundary, as stored by PostGIS.
 * Step 2: the same boundary moved inwards by the trim (ST_Buffer with a negative
 * distance, in the parcel's UTM zone so the distance is real metres). Pixels on
 * the edge mix the crop with roads, trees and the neighbour's field.
 *
 * A trim can split an hourglass-shaped parcel in two; the larger part is kept.
 * A parcel narrower than twice the trim has nothing left, and comes back with
 * `trimmed_boundary` NULL — the caller then uses the whole parcel and says so.
 * With a trim of 0 the stored boundary is passed through untouched.
 */
const ANALYSIS_SELECT = (trimParam) => `
  SELECT p.id, p.name, p.owner_id, s.last_acquired_on,
         ST_AsGeoJSON(p.boundary)::json AS boundary,
         ST_Area(p.boundary::geography) AS area_m2,
         ST_X(ST_Centroid(p.boundary)) AS lon,
         ST_Y(ST_Centroid(p.boundary)) AS lat,
         t.srid,
         ST_AsGeoJSON(t.trimmed)::json AS trimmed_boundary,
         COALESCE(ST_Area(t.trimmed::geography), 0) AS trimmed_m2
  FROM parcels p
  LEFT JOIN satellite_parcel_status s ON s.parcel_id = p.id
  CROSS JOIN LATERAL (
    SELECT z.srid,
           CASE WHEN ${trimParam}::float8 <= 0 THEN p.boundary
                ELSE (SELECT d.geom
                      FROM ST_Dump(ST_Transform(
                             ST_Buffer(ST_Transform(p.boundary, z.srid), -${trimParam}::float8), 4326)) d
                      ORDER BY ST_Area(d.geom) DESC LIMIT 1)
           END AS trimmed
    FROM (SELECT (CASE WHEN ST_Y(ST_Centroid(p.boundary)) >= 0 THEN 32600 ELSE 32700 END
                  + floor((ST_X(ST_Centroid(p.boundary)) + 180) / 6)::int + 1) AS srid) z
  ) t`;

function shapeAnalysisRow(r, trimM) {
  const trimmed = r.trimmed_boundary;
  return {
    id: r.id,
    name: r.name,
    owner_id: r.owner_id,
    last_acquired_on: r.last_acquired_on,
    boundary: r.boundary,
    area_m2: Number(r.area_m2),
    lon: Number(r.lon),
    lat: Number(r.lat),
    srid: Number(r.srid),
    trim: trimmed
      ? { requestedM: trimM, appliedM: trimM, ring: trimmed.coordinates[0], areaM2: Number(r.trimmed_m2) }
      : { requestedM: trimM, appliedM: 0, ring: r.boundary.coordinates[0], areaM2: Number(r.area_m2) },
  };
}

/**
 * Parcels due a satellite run (NFR-P3), with steps 1 and 2 already applied.
 *
 * Due when never run, when the last success is older than `intervalDays`, or when
 * the last attempt failed more than `retryHours` ago. Oldest attempt first, so a
 * parcel that keeps failing cannot starve the rest when `limit` bites.
 * `parcelIds` narrows the run — the tests share the dev database, and a stubbed
 * run over every parcel would mark real farms as done for the week.
 */
async function parcelsDue(now, { intervalDays, retryHours, limit, parcelIds = null, edgeTrimM = 0 }) {
  const { rows } = await query(
    `${ANALYSIS_SELECT('$6')}
     WHERE p.is_active AND p.boundary IS NOT NULL
       AND ($5::uuid[] IS NULL OR p.id = ANY($5::uuid[]))
       -- Every plan includes satellite monitoring (billing/plans.js), so the
       -- weekly run covers every landowner; plans differ only in parcel count.
       AND (s.parcel_id IS NULL
            OR (s.status = 'retry'
                AND s.last_attempt_at < $1::timestamptz - make_interval(hours => $3))
            OR (s.status <> 'retry'
                AND (s.last_success_at IS NULL
                     OR s.last_success_at < $1::timestamptz - make_interval(days => $2))))
     ORDER BY s.last_attempt_at ASC NULLS FIRST
     LIMIT $4`,
    [now, intervalDays, retryHours, limit, parcelIds, edgeTrimM],
  );
  return rows.map((r) => shapeAnalysisRow(r, edgeTrimM));
}

/** Every active parcel that has a boundary — what the manual run means by "all". */
async function analysableParcelIds() {
  const { rows } = await query(
    `SELECT id FROM parcels WHERE is_active AND boundary IS NOT NULL ORDER BY created_at`,
  );
  return rows.map((r) => r.id);
}

/** Steps 1 and 2 for one parcel, whatever its schedule — for the manual run. */
async function parcelForAnalysis(parcelId, { edgeTrimM = 0 } = {}) {
  const { rows } = await query(
    `${ANALYSIS_SELECT('$2')} WHERE p.id = $1 AND p.boundary IS NOT NULL`,
    [parcelId, edgeTrimM],
  );
  return rows[0] ? shapeAnalysisRow(rows[0], edgeTrimM) : null;
}

/**
 * Store one pass. Returns null if this parcel already has a scene for that date —
 * the job re-reading an overlapping window must not process a pass twice.
 */
async function insertScene(s) {
  const { rows } = await query(
    `INSERT INTO satellite_scenes
       (parcel_id, acquired_on, acquired_at, image_ids, status, cloud_pct, pixel_size_m,
        pixel_count, ndvi_mean, ndvi_min, ndvi_max, ndmi_mean, stressed_pct, pixels, edge_trim_m)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15)
     ON CONFLICT (parcel_id, acquired_on) DO NOTHING
     RETURNING ${SCENE_COLUMNS}`,
    [s.parcelId, s.acquiredOn, s.acquiredAt, s.imageIds, s.status, s.cloudPct, s.pixelSize,
     s.pixelCount, s.ndviMean, s.ndviMin, s.ndviMax, s.ndmiMean, s.stressedPct,
     JSON.stringify(s.pixels), s.edgeTrimM ?? 0],
  );
  return rows[0] || null;
}

/**
 * The outline of one zone, for the map and for overlap checks.
 *
 * The model (DBSCAN, in ml/satellite-service) decides which pixels form the zone; PostGIS
 * only draws it. Each pixel is its own square in the UTM zone, grown by 1 cm so
 * neighbours overlap rather than leaving float-precision slivers, and the squares
 * are unioned. The zone's area is pixel count × pixel area, not this outline's
 * area, so the 1 cm never inflates a figure.
 *
 * @param {number[][]} pixels [lon, lat, …]
 * @returns {Promise<string>} GeoJSON MultiPolygon
 */
async function zoneOutline(pixels, { srid, pixelSize }) {
  const { rows } = await query(
    `SELECT ST_AsGeoJSON(ST_Multi(ST_Transform(ST_Union(ST_Expand(
              ST_Transform(ST_SetSRID(ST_MakePoint(p.lon, p.lat), 4326), $2::int),
              $3::float8 / 2 + 0.01)), 4326)), 7) AS outline
     FROM jsonb_to_recordset($1::jsonb) AS p(lon float8, lat float8)`,
    [JSON.stringify(pixels.map(([lon, lat]) => ({ lon, lat }))), srid, pixelSize],
  );
  return rows[0].outline;
}

/**
 * The usable scene before `acquiredOn`, with its pixels, for the comparison
 * with the previous pass (strategy step 6).
 */
async function previousUsableScene(parcelId, acquiredOn) {
  const { rows } = await query(
    `SELECT ${SCENE_COLUMNS}, pixels FROM satellite_scenes
     WHERE parcel_id = $1 AND status = 'usable' AND acquired_on < $2
     ORDER BY acquired_on DESC LIMIT 1`,
    [parcelId, acquiredOn],
  );
  return rows[0] || null;
}

async function insertZone(z) {
  const { rows } = await query(
    `INSERT INTO satellite_zones
       (parcel_id, scene_id, zone_no, boundary, centroid, area_ha, pixel_count, mean_ndvi,
        mean_ndmi, prev_mean_ndvi, prev_acquired_on, ndvi_drop_pct, rest_mean_ndvi, severity,
        likely_cause, confirmed, confirmation, model_version, cause_explanation)
     VALUES ($1,$2,$3,
             ST_Multi(ST_SetSRID(ST_GeomFromGeoJSON($4), 4326)),
             ST_SetSRID(ST_MakePoint($5, $6), 4326),
             $7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20)
     ON CONFLICT (scene_id, zone_no) DO NOTHING
     RETURNING id`,
    [z.parcelId, z.sceneId, z.zoneNo, z.boundary, z.lng, z.lat, z.areaHa, z.pixelCount,
     z.meanNdvi, z.meanNdmi, z.prevMeanNdvi, z.prevAcquiredOn, z.ndviDropPct, z.restMeanNdvi,
     z.severity, z.likelyCause, z.confirmed, z.confirmation, z.modelVersion ?? null,
     z.causeExplanation ?? null],
  );
  return rows[0]?.id || null;
}

/**
 * The open satellite risk this zone overlaps, if any.
 *
 * A stressed patch is still stressed next week. Without this, every pass over an
 * unfixed problem would raise a fresh task for the same ground.
 */
async function openRiskOverlapping(parcelId, zoneId) {
  const { rows } = await query(
    `SELECT r.id
     FROM satellite_zones z
     JOIN risk_log r ON r.id = z.risk_id
     WHERE z.parcel_id = $1 AND z.id <> $2
       AND r.status IN ('open','assigned')
       AND ST_Intersects(z.boundary, (SELECT boundary FROM satellite_zones WHERE id = $2))
     ORDER BY r.detected_at DESC
     LIMIT 1`,
    [parcelId, zoneId],
  );
  return rows[0]?.id || null;
}

async function linkZoneToRisk(zoneId, riskId) {
  await query('UPDATE satellite_zones SET risk_id = $2 WHERE id = $1', [zoneId, riskId]);
}

/** Zones of a scene over an earlier risk's patch, not yet filed anywhere, filed under a new one. */
async function adoptZones(sceneId, fromRiskId, toRiskId) {
  const { rowCount } = await query(
    `UPDATE satellite_zones SET risk_id = $3
     WHERE scene_id = $1 AND risk_id IS NULL
       AND ST_Intersects(boundary,
             (SELECT ST_Union(boundary) FROM satellite_zones WHERE risk_id = $2))`,
    [sceneId, fromRiskId, toRiskId],
  );
  return rowCount;
}

/**
 * The parcel's NDVI badge (FR2.2). Only ever moves forward in time — the job
 * processes passes oldest first, but a re-run must not overwrite a newer reading.
 */
async function updateParcelNdvi(parcelId, ndvi, acquiredOn) {
  await query(
    `UPDATE parcels SET ndvi_score = $2, ndvi_observed_on = $3
     WHERE id = $1 AND (ndvi_observed_on IS NULL OR ndvi_observed_on <= $3)`,
    [parcelId, ndvi, acquiredOn],
  );
}

/** Each of these parcels that has a measured NDVI badge (FR2.2), lowest first. */
async function parcelNdvi(parcelIds) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT id, name, ndvi_score, ndvi_observed_on
       FROM parcels
      WHERE id = ANY($1::uuid[]) AND is_active AND ndvi_score IS NOT NULL
      ORDER BY ndvi_score ASC, name`,
    [parcelIds],
  );
  return rows;
}

async function markSuccess(parcelId, lastAcquiredOn) {
  await query(
    `INSERT INTO satellite_parcel_status
       (parcel_id, last_attempt_at, last_success_at, last_acquired_on, status,
        consecutive_failures, last_error)
     VALUES ($1, NOW(), NOW(), $2, 'ok', 0, NULL)
     ON CONFLICT (parcel_id) DO UPDATE SET
       last_attempt_at = NOW(), last_success_at = NOW(), status = 'ok',
       consecutive_failures = 0, last_error = NULL,
       last_acquired_on = GREATEST(satellite_parcel_status.last_acquired_on,
                                   EXCLUDED.last_acquired_on)`,
    [parcelId, lastAcquiredOn],
  );
}

async function markFailure(parcelId, message) {
  await query(
    `INSERT INTO satellite_parcel_status
       (parcel_id, last_attempt_at, status, consecutive_failures, last_error)
     VALUES ($1, NOW(), 'retry', 1, $2)
     ON CONFLICT (parcel_id) DO UPDATE SET
       last_attempt_at = NOW(), status = 'retry',
       consecutive_failures = satellite_parcel_status.consecutive_failures + 1,
       last_error = EXCLUDED.last_error`,
    [parcelId, String(message).slice(0, 500)],
  );
}

// ---------------------------------------------------------------------------
// Read side
// ---------------------------------------------------------------------------

/** Run state for one parcel. `status` is null when the job has never reached it. */
async function monitoringStatus(parcelId) {
  const { rows } = await query(
    `SELECT (p.boundary IS NOT NULL) AS has_boundary,
            s.status, s.last_attempt_at, s.last_success_at, s.last_acquired_on,
            s.consecutive_failures
     FROM parcels p
     LEFT JOIN satellite_parcel_status s ON s.parcel_id = p.id
     WHERE p.id = $1`,
    [parcelId],
  );
  return rows[0] || null;
}

async function latestScene(parcelId, { status, withPixels = false } = {}) {
  const { rows } = await query(
    `SELECT ${SCENE_COLUMNS}${withPixels ? ', pixels' : ''}
     FROM satellite_scenes
     WHERE parcel_id = $1 AND ($2::text IS NULL OR status = $2)
     ORDER BY acquired_on DESC LIMIT 1`,
    [parcelId, status ?? null],
  );
  return rows[0] || null;
}

async function sceneHistory(parcelId, limit) {
  const { rows } = await query(
    `SELECT ${SCENE_COLUMNS} FROM satellite_scenes
     WHERE parcel_id = $1
     ORDER BY acquired_on DESC LIMIT $2`,
    [parcelId, limit],
  );
  return rows;
}

async function zonesForScene(sceneId) {
  const { rows } = await query(
    `SELECT ${ZONE_COLUMNS}, ${ZONE_RISK_COLUMNS}
     FROM satellite_zones z ${ZONE_RISK_JOIN}
     WHERE z.scene_id = $1
     ORDER BY z.confirmed DESC, z.mean_ndvi ASC`,
    [sceneId],
  );
  return rows;
}

async function findZone(zoneId) {
  const { rows } = await query(
    `SELECT ${ZONE_COLUMNS}, ${ZONE_RISK_COLUMNS}, s.acquired_on, p.name AS parcel_name
     FROM satellite_zones z ${ZONE_RISK_JOIN}
     JOIN satellite_scenes s ON s.id = z.scene_id
     JOIN parcels p          ON p.id = z.parcel_id
     WHERE z.id = $1`,
    [zoneId],
  );
  return rows[0] || null;
}

module.exports = {
  parcelsDue, parcelForAnalysis, analysableParcelIds, insertScene, zoneOutline, previousUsableScene,
  insertZone, openRiskOverlapping, linkZoneToRisk, adoptZones, updateParcelNdvi, markSuccess, markFailure,
  monitoringStatus, latestScene, sceneHistory, zonesForScene, findZone, parcelNdvi,
};
