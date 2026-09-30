const { query } = require('../../config/database');

const OBSERVATION_COLUMNS = `id, parcel_id, observed_at, temp_c, feels_like_c, humidity_pct,
       wind_kmh, wind_deg, uv_index, rain_mm, condition, condition_code, fetched_at`;

const FORECAST_COLUMNS = `id, parcel_id, forecast_date, min_c, max_c, humidity_pct, wind_kmh,
       rain_mm, rain_probability_pct, condition, condition_code, fetched_at`;

const ALERT_COLUMNS = `id, parcel_id, event_type, severity, forecast_date, starts_at, ends_at,
       headline, detail, recommendations, acknowledged_by, acknowledged_at, created_at`;

/**
 * Every active parcel the poller should fetch, with the point to fetch for.
 *
 * The centroid comes from the PostGIS boundary — the same polygon the geofence
 * uses — so weather is reported for the middle of the field rather than for a
 * town name typed into `location`. Parcels with no boundary are skipped: there is
 * no honest coordinate to ask about.
 */
async function parcelsToPoll() {
  const { rows } = await query(
    `SELECT id, name,
            ST_Y(ST_Centroid(boundary)) AS lat,
            ST_X(ST_Centroid(boundary)) AS lon
     FROM parcels
     WHERE is_active AND boundary IS NOT NULL`,
  );
  return rows.map((r) => ({ id: r.id, name: r.name, lat: Number(r.lat), lon: Number(r.lon) }));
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

async function upsertForecast(parcelId, f) {
  const { rows } = await query(
    `INSERT INTO weather_forecasts
       (parcel_id, forecast_date, min_c, max_c, humidity_pct, wind_kmh, rain_mm,
        rain_probability_pct, condition, condition_code, raw, fetched_at)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,NOW())
     ON CONFLICT (parcel_id, forecast_date) DO UPDATE SET
       min_c = EXCLUDED.min_c, max_c = EXCLUDED.max_c,
       humidity_pct = EXCLUDED.humidity_pct, wind_kmh = EXCLUDED.wind_kmh,
       rain_mm = EXCLUDED.rain_mm, rain_probability_pct = EXCLUDED.rain_probability_pct,
       condition = EXCLUDED.condition, condition_code = EXCLUDED.condition_code,
       raw = EXCLUDED.raw, fetched_at = NOW()
     RETURNING ${FORECAST_COLUMNS}`,
    [parcelId, f.forecastDate, f.minC, f.maxC, f.humidityPct, f.windKmh, f.rainMm,
     f.rainProbabilityPct, f.condition, f.conditionCode, JSON.stringify(f.raw ?? null)],
  );
  return rows[0];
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
     WHERE parcel_id = $1 AND forecast_date >= CURRENT_DATE
     ORDER BY forecast_date LIMIT $2`,
    [parcelId, days],
  );
  return rows;
}

/** FR8.6: up to two years of past readings, one row per day. */
async function history(parcelId, { from, to }) {
  const { rows } = await query(
    `SELECT date_trunc('day', observed_at)::date AS day,
            ROUND(AVG(temp_c)::numeric, 1) AS avg_temp_c,
            ROUND(MIN(temp_c)::numeric, 1) AS min_temp_c,
            ROUND(MAX(temp_c)::numeric, 1) AS max_temp_c,
            ROUND(AVG(humidity_pct)::numeric, 0) AS avg_humidity_pct,
            ROUND(SUM(rain_mm)::numeric, 1) AS rain_mm
     FROM weather_observations
     WHERE parcel_id = $1
       AND ($2::date IS NULL OR observed_at >= $2)
       AND ($3::date IS NULL OR observed_at < ($3::date + 1))
     GROUP BY day
     ORDER BY day DESC`,
    [parcelId, from ?? null, to ?? null],
  );
  return rows;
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
       AND a.forecast_date >= CURRENT_DATE - 1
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
  parcelsToPoll, upsertObservation, upsertForecast,
  latestObservation, forecastFor, history,
  raiseAlert, listAlerts, findAlertById, acknowledgeAlert,
  OBSERVATION_COLUMNS, FORECAST_COLUMNS, ALERT_COLUMNS,
};
