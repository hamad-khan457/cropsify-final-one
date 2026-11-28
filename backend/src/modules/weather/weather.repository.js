const { query } = require('../../config/database');

const OBSERVATION_COLUMNS = `id, parcel_id, observed_at, temp_c, feels_like_c, humidity_pct,
       wind_kmh, wind_deg, uv_index, rain_mm, condition, condition_code, fetched_at`;

const FORECAST_COLUMNS = `id, parcel_id, forecast_date, min_c, max_c, mean_c, humidity_pct, wind_kmh,
       rain_mm, rain_probability_pct, et0_mm, hourly, condition, condition_code, source, fetched_at`;

const ALERT_COLUMNS = `id, parcel_id, event_type, severity, forecast_date, starts_at, ends_at,
       headline, detail, recommendations, acknowledged_by, acknowledged_at, created_at`;

/**
 * Today as a Pakistani calendar date. Forecast days are stored in Pakistan time,
 * and CURRENT_DATE is the server's UTC date — which is still yesterday until 5 am.
 */
const KARACHI_TODAY = "(NOW() AT TIME ZONE 'Asia/Karachi')::date";

/**
 * Every active parcel the poller should fetch, with the point to fetch for.
 *
 * The centroid comes from the PostGIS boundary — the same polygon the geofence
 * uses — so weather is reported for the middle of the field rather than for a
 * town name typed into `location`. Parcels with no boundary are skipped: there is
 * no honest coordinate to ask about.
 *
 * `parcelIds` narrows the run to those parcels. The tests pass their own, so a
 * stub provider never writes invented weather onto somebody's real farm in a
 * shared database.
 */
async function parcelsToPoll(parcelIds = null) {
  const { rows } = await query(
    `SELECT id, name,
            ST_Y(ST_Centroid(boundary)) AS lat,
            ST_X(ST_Centroid(boundary)) AS lon
     FROM parcels
     WHERE is_active AND boundary IS NOT NULL
       AND ($1::uuid[] IS NULL OR id = ANY($1::uuid[]))`,
    [parcelIds],
  );
  return rows.map((r) => ({ id: r.id, name: r.name, lat: Number(r.lat), lon: Number(r.lon) }));
}

/** When this parcel's weather was last fetched, or null if never. */
async function lastFetchedAt(parcelId) {
  const { rows } = await query(
    'SELECT MAX(fetched_at) AS fetched_at FROM weather_observations WHERE parcel_id = $1',
    [parcelId],
  );
  return rows[0]?.fetched_at || null;
}

/**
 * The switcher's one-line view of every parcel: the latest reading and how many
 * alerts are still waiting to be seen. One query for all of them.
 */
async function summaries(parcelIds) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT p.id AS parcel_id, p.name, p.location,
            o.temp_c, o.condition, o.condition_code, o.observed_at,
            (SELECT COUNT(*)::int FROM weather_alerts a
              WHERE a.parcel_id = p.id AND a.acknowledged_at IS NULL
                AND a.forecast_date >= ${KARACHI_TODAY} - 1) AS open_alerts
     FROM parcels p
     LEFT JOIN LATERAL (
       SELECT temp_c, condition, condition_code, observed_at
       FROM weather_observations
       WHERE parcel_id = p.id
       ORDER BY observed_at DESC LIMIT 1
     ) o ON TRUE
     WHERE p.id = ANY($1::uuid[]) AND p.is_active
     ORDER BY p.name`,
    [parcelIds],
  );
  return rows;
}

async function upsertObservation(parcelId, o) {
  const { rows } = await query(
    `INSERT INTO weather_observations
       (parcel_id, observed_at, temp_c, feels_like_c, humidity_pct, wind_kmh, wind_deg,
        uv_index, rain_mm, condition, condition_code, raw, fetched_at)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,NOW())
     ON CONFLICT (parcel_id, observed_at) DO UPDATE SET
       temp_c = EXCLUDED.temp_c, feels_like_c = EXCLUDED.feels_like_c,
       humidity_pct = EXCLUDED.humidity_pct, wind_kmh = EXCLUDED.wind_kmh,
       wind_deg = EXCLUDED.wind_deg, uv_index = EXCLUDED.uv_index,
       rain_mm = EXCLUDED.rain_mm, condition = EXCLUDED.condition,
       condition_code = EXCLUDED.condition_code, raw = EXCLUDED.raw, fetched_at = NOW()
     RETURNING ${OBSERVATION_COLUMNS}`,
    [parcelId, o.observedAt, o.tempC, o.feelsLikeC, o.humidityPct, o.windKmh, o.windDeg,
     o.uvIndex, o.rainMm, o.condition, o.conditionCode, JSON.stringify(o.raw ?? null)],
  );
  return rows[0];
}

/**
 * A forecast day — or one of the past days the forecast API reports.
 *
 * Never overwrites an archived day: the archive is the better record of what
 * happened, and the poller re-sending last week every half hour must not
 * replace it.
 */
async function upsertForecast(parcelId, f) {
  const { rows } = await query(
    `INSERT INTO weather_forecasts
       (parcel_id, forecast_date, min_c, max_c, mean_c, humidity_pct, wind_kmh, rain_mm,
        rain_probability_pct, et0_mm, hourly, condition, condition_code, raw, source, fetched_at)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,'forecast',NOW())
     ON CONFLICT (parcel_id, forecast_date) DO UPDATE SET
       min_c = EXCLUDED.min_c, max_c = EXCLUDED.max_c, mean_c = EXCLUDED.mean_c,
       humidity_pct = EXCLUDED.humidity_pct, wind_kmh = EXCLUDED.wind_kmh,
       rain_mm = EXCLUDED.rain_mm, rain_probability_pct = EXCLUDED.rain_probability_pct,
       et0_mm = EXCLUDED.et0_mm, hourly = EXCLUDED.hourly,
       condition = EXCLUDED.condition, condition_code = EXCLUDED.condition_code,
       raw = EXCLUDED.raw, source = 'forecast', fetched_at = NOW()
     WHERE weather_forecasts.source <> 'archive'
     RETURNING ${FORECAST_COLUMNS}`,
    [parcelId, f.forecastDate, f.minC, f.maxC, f.meanC ?? null, f.humidityPct, f.windKmh,
     f.rainMm, f.rainProbabilityPct, f.et0Mm ?? null,
     f.hourly ? JSON.stringify(f.hourly) : null,
     f.condition, f.conditionCode, JSON.stringify(f.raw ?? null)],
  );
  return rows[0] || null;
}

/** An archived day (FR8.6). Replaces whatever the forecast API said about it. */
async function upsertArchivedDay(parcelId, d) {
  await query(
    `INSERT INTO weather_forecasts
       (parcel_id, forecast_date, min_c, max_c, mean_c, humidity_pct, rain_mm, et0_mm,
        source, fetched_at)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,'archive',NOW())
     ON CONFLICT (parcel_id, forecast_date) DO UPDATE SET
       min_c = EXCLUDED.min_c, max_c = EXCLUDED.max_c, mean_c = EXCLUDED.mean_c,
       humidity_pct = EXCLUDED.humidity_pct, rain_mm = EXCLUDED.rain_mm,
       et0_mm = EXCLUDED.et0_mm, wind_kmh = NULL, rain_probability_pct = NULL,
       hourly = NULL, condition = NULL, condition_code = NULL, raw = NULL,
       source = 'archive', fetched_at = NOW()`,
    [parcelId, d.forecastDate, d.minC, d.maxC, d.meanC ?? null, d.humidityPct ?? null,
     d.rainMm, d.et0Mm ?? null],
  );
}

/** The newest archived day for a parcel — where the backfill resumes. */
async function latestArchivedDay(parcelId) {
  const { rows } = await query(
    `SELECT MAX(forecast_date)::text AS day FROM weather_forecasts
     WHERE parcel_id = $1 AND source = 'archive'`,
    [parcelId],
  );
  return rows[0]?.day || null;
}

/** The last `days` days before today, oldest first — what actually fell. */
async function recentDays(parcelId, days = 7) {
  const { rows } = await query(
    `SELECT ${FORECAST_COLUMNS} FROM weather_forecasts
     WHERE parcel_id = $1
       AND forecast_date >= ${KARACHI_TODAY} - $2::int
       AND forecast_date <  ${KARACHI_TODAY}
     ORDER BY forecast_date`,
    [parcelId, days],
  );
  return rows;
}

async function latestObservation(parcelId) {
  const { rows } = await query(
    `SELECT ${OBSERVATION_COLUMNS} FROM weather_observations
     WHERE parcel_id = $1 ORDER BY observed_at DESC LIMIT 1`,
    [parcelId],
  );
  return rows[0] || null;
}

/** Today onward — a forecast for a day that has passed is history, not a forecast. */
async function forecastFor(parcelId, days = 7) {
  const { rows } = await query(
    `SELECT ${FORECAST_COLUMNS} FROM weather_forecasts
     WHERE parcel_id = $1 AND forecast_date >= ${KARACHI_TODAY}
     ORDER BY forecast_date LIMIT $2`,
    [parcelId, days],
  );
  return rows;
}

/**
 * FR8.6: one row per Pakistani day between two dates, newest first.
 *
 * A day's record comes from the daily rows (the archive, or the forecast API's
 * report of a past day). A day with neither — today, or a parcel the backfill
 * has not reached — falls back to our own half-hourly readings, labelled
 * 'observed' so a thin day is never passed off as a full record.
 */
async function history(parcelId, { from, to }) {
  const { rows } = await query(
    `WITH daily AS (
       SELECT forecast_date AS day,
              ROUND(COALESCE(mean_c, (min_c + max_c) / 2)::numeric, 1) AS avg_temp_c,
              min_c AS min_temp_c, max_c AS max_temp_c,
              humidity_pct AS avg_humidity_pct, rain_mm, et0_mm, source
       FROM weather_forecasts
       WHERE parcel_id = $1 AND forecast_date < ${KARACHI_TODAY}
         AND forecast_date BETWEEN $2::date AND $3::date
     ), observed AS (
       SELECT (observed_at AT TIME ZONE 'Asia/Karachi')::date AS day,
              ROUND(AVG(temp_c)::numeric, 1) AS avg_temp_c,
              ROUND(MIN(temp_c)::numeric, 1) AS min_temp_c,
              ROUND(MAX(temp_c)::numeric, 1) AS max_temp_c,
              ROUND(AVG(humidity_pct)::numeric, 0) AS avg_humidity_pct,
              ROUND(SUM(rain_mm)::numeric, 1) AS rain_mm,
              NULL::numeric AS et0_mm, 'observed'::text AS source
       FROM weather_observations
       WHERE parcel_id = $1
         AND (observed_at AT TIME ZONE 'Asia/Karachi')::date BETWEEN $2::date AND $3::date
       GROUP BY 1
     )
     SELECT day::text AS day, avg_temp_c, min_temp_c, max_temp_c, avg_humidity_pct,
            rain_mm, et0_mm, source
     FROM (
       SELECT * FROM daily
       UNION ALL
       SELECT * FROM observed WHERE day NOT IN (SELECT day FROM daily)
     ) merged
     ORDER BY merged.day DESC`,
    [parcelId, from, to],
  );
  return rows;
}

/** The parcel's recorded seasons, for FE-3's weather-against-yield comparison. */
async function cropHistory(parcelId) {
  const { rows } = await query(
    `SELECT id, crop_name, season, year, yield_mds
     FROM crop_history WHERE parcel_id = $1 AND season IS NOT NULL AND year IS NOT NULL
     ORDER BY year DESC, season`,
    [parcelId],
  );
  return rows;
}

/**
 * What the crop advisory needs to know about the parcel's season: the active
 * plan (crop, sowing date, stage boundaries), the activities due in the next
 * five days, and the ones the weather job has moved recently.
 *
 * Null when the parcel has no active plan — the advisory then says it is
 * giving general advice rather than inventing a crop.
 */
async function activePlanContext(parcelId) {
  const { rows: plans } = await query(
    `SELECT sp.id, sp.crop_id, sp.crop_name, sp.sowing_date::text AS sowing_date,
            sp.harvest_date::text AS harvest_date, sp.generated_from, p.soil_type,
            p.irrigation, p.area_acres, p.name AS parcel_name
     FROM seasonal_plans sp JOIN parcels p ON p.id = sp.parcel_id
     WHERE sp.parcel_id = $1 AND sp.status = 'active'
     LIMIT 1`,
    [parcelId],
  );
  const plan = plans[0];
  if (!plan) return null;

  const [{ rows: upcoming }, { rows: changes }, { rows: watered }, { rows: irrigations }] =
    await Promise.all([
    query(
      `SELECT id, activity_type, title, stage, scheduled_date::text AS scheduled_date
       FROM plan_activities
       WHERE plan_id = $1 AND status IN ('pending', 'task_created')
         AND scheduled_date BETWEEN ${KARACHI_TODAY} AND ${KARACHI_TODAY} + 5
       ORDER BY scheduled_date, sort_order`,
      [plan.id],
    ),
    query(
      `SELECT id, activity_type, title, original_date::text AS original_date,
              scheduled_date::text AS scheduled_date, reschedule_reason
       FROM plan_activities
       WHERE plan_id = $1 AND reschedule_reason IS NOT NULL
         AND scheduled_date <> original_date
         AND scheduled_date >= ${KARACHI_TODAY} - 7
       ORDER BY scheduled_date`,
      [plan.id],
    ),
    // The water balance counts from the last watering the calendar knows about.
    // A skipped one did not happen; anything else on a past date is taken as done.
    query(
      // A watering marked done today counts at once: the manager has just
      // filled the root zone, and telling them to irrigate again would be wrong.
      // Done is the activity marked done, or its task finished by whoever had it.
      `SELECT MAX(a.scheduled_date) FILTER (WHERE a.scheduled_date < ${KARACHI_TODAY})::text AS day,
              COALESCE(BOOL_OR(a.activity_type = 'irrigation'
                               AND a.scheduled_date = ${KARACHI_TODAY}
                               AND (a.status = 'done'
                                    OR t.status IN ('done', 'pending_review', 'approved'))),
                       FALSE) AS today
       FROM plan_activities a
       LEFT JOIN tasks t ON t.id = a.task_id
       WHERE a.plan_id = $1 AND a.activity_type IN ('irrigation', 'sowing')
         AND a.status <> 'skipped' AND a.scheduled_date <= ${KARACHI_TODAY}`,
      [plan.id],
    ),
    // The irrigation plan sets the calendar's waterings against the balance.
    query(
      `SELECT id, title, status, task_id, scheduled_date::text AS scheduled_date,
              original_date::text AS original_date
       FROM plan_activities
       WHERE plan_id = $1 AND activity_type = 'irrigation'
         AND status IN ('pending', 'task_created')
         AND scheduled_date BETWEEN ${KARACHI_TODAY} - 3 AND ${KARACHI_TODAY} + 10
       ORDER BY scheduled_date`,
      [plan.id],
    ),
  ]);

  return {
    planId: plan.id,
    cropId: plan.crop_id,
    cropName: plan.crop_name,
    sowingDate: plan.sowing_date,
    harvestDate: plan.harvest_date,
    stageBoundaries: plan.generated_from?.stageBoundaries || [],
    soilType: plan.soil_type,
    irrigationSource: plan.irrigation,
    areaAcres: plan.area_acres === null ? null : Number(plan.area_acres),
    parcelName: plan.parcel_name,
    lastIrrigationDate: watered[0]?.day || null,
    wateredToday: Boolean(watered[0]?.today),
    upcoming,
    irrigations,
    calendarChanges: changes,
  };
}

/**
 * Raise an alert, or leave the existing one alone.
 *
 * DO NOTHING rather than DO UPDATE on purpose: re-raising would be harmless, but
 * it would also wipe an acknowledgement every half hour and put the same
 * undismissable card back in front of a manager who has already dealt with it.
 */
async function raiseAlert(alert) {
  const { rows } = await query(
    `INSERT INTO weather_alerts
       (parcel_id, event_type, severity, forecast_date, starts_at, ends_at,
        headline, detail, recommendations)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)
     ON CONFLICT (parcel_id, event_type, forecast_date) DO NOTHING
     RETURNING ${ALERT_COLUMNS}`,
    [alert.parcelId, alert.eventType, alert.severity, alert.forecastDate,
     alert.startsAt ?? null, alert.endsAt ?? null, alert.headline, alert.detail ?? null,
     JSON.stringify(alert.recommendations ?? [])],
  );
  return rows[0] || null;
}

async function listAlerts(parcelIds, { parcelId, includeAcknowledged = false } = {}) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT a.${ALERT_COLUMNS.split(/,\s*/).join(', a.')}, p.name AS parcel_name
     FROM weather_alerts a
     JOIN parcels p ON p.id = a.parcel_id
     WHERE a.parcel_id = ANY($1::uuid[])
       AND ($2::uuid IS NULL OR a.parcel_id = $2)
       AND ($3::boolean OR a.acknowledged_at IS NULL)
       -- Yesterday's storm is not news.
       AND a.forecast_date >= ${KARACHI_TODAY} - 1
     ORDER BY a.forecast_date, a.severity DESC, a.created_at DESC`,
    [parcelIds, parcelId ?? null, includeAcknowledged],
  );
  return rows;
}

async function findAlertById(id) {
  const { rows } = await query(`SELECT ${ALERT_COLUMNS} FROM weather_alerts WHERE id = $1`, [id]);
  return rows[0] || null;
}

async function acknowledgeAlert(id, userId) {
  const { rows } = await query(
    `UPDATE weather_alerts
     SET acknowledged_by = $2, acknowledged_at = NOW()
     WHERE id = $1 AND acknowledged_at IS NULL
     RETURNING ${ALERT_COLUMNS}`,
    [id, userId],
  );
  return rows[0] || null;
}

module.exports = {
  parcelsToPoll, lastFetchedAt, summaries, upsertObservation, upsertForecast,
  upsertArchivedDay, latestArchivedDay, recentDays,
  latestObservation, forecastFor, history, cropHistory, activePlanContext,
  raiseAlert, listAlerts, findAlertById, acknowledgeAlert,
  OBSERVATION_COLUMNS, FORECAST_COLUMNS, ALERT_COLUMNS,
};
