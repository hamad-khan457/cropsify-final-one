-- =============================================================================
-- Migration 018: weather observations, forecasts and alerts
--
--   Weather is polled on a schedule and cached per parcel, never fetched on a
--   client's request (ER28). Three reasons: a provider quota shared across every
--   user would be exhausted by one busy morning, a screen that waits on a third
--   party is a screen that hangs when they are slow, and an alert has to be
--   evaluated whether or not anyone happens to be looking.
--
--   Everything carries `fetched_at`, so the API can say how old a reading is
--   rather than presenting stale data as current (LI-7).
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- weather_observations  (FR8.1 — current conditions per parcel)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS weather_observations (
  id            UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  parcel_id     UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  -- The provider's own timestamp for the reading, not when we stored it.
  observed_at   TIMESTAMPTZ   NOT NULL,

  temp_c        DECIMAL(5,2),
  feels_like_c  DECIMAL(5,2),
  humidity_pct  SMALLINT,
  wind_kmh      DECIMAL(6,2),
  wind_deg      SMALLINT,
  uv_index      DECIMAL(4,2),
  rain_mm       DECIMAL(6,2),
  condition     VARCHAR(60),
  -- The provider's machine-readable code, kept alongside the human text so the
  -- app can pick an icon without string-matching English.
  condition_code VARCHAR(20),

  -- The untouched provider payload. Cheap to keep, and the only way to answer
  -- "what did they actually send us" when a reading looks wrong.
  raw           JSONB,
  fetched_at    TIMESTAMPTZ   NOT NULL DEFAULT NOW(),

  -- Re-polling the same reading updates rather than stacking duplicates.
  UNIQUE (parcel_id, observed_at)
);

CREATE INDEX IF NOT EXISTS idx_weather_obs_parcel
  ON weather_observations (parcel_id, observed_at DESC);

-- ---------------------------------------------------------------------------
-- weather_forecasts  (FR8.2 — the 7-day strip)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS weather_forecasts (
  id                   UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  parcel_id            UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  forecast_date        DATE          NOT NULL,

  min_c                DECIMAL(5,2),
  max_c                DECIMAL(5,2),
  humidity_pct         SMALLINT,
  wind_kmh             DECIMAL(6,2),
  rain_mm              DECIMAL(6,2),
  rain_probability_pct SMALLINT,
  condition            VARCHAR(60),
  condition_code       VARCHAR(20),

  raw                  JSONB,
  fetched_at           TIMESTAMPTZ   NOT NULL DEFAULT NOW(),

  -- One row per parcel per day, replaced as the forecast is refined.
  UNIQUE (parcel_id, forecast_date)
);

CREATE INDEX IF NOT EXISTS idx_weather_forecast_parcel
  ON weather_forecasts (parcel_id, forecast_date);

-- ---------------------------------------------------------------------------
-- weather_alerts  (FR8.3, FR8.8, ER29)
--
--   FR8.8 makes an extreme-weather card undismissable until acknowledged, so the
--   acknowledgement has to be a stored fact rather than client-side state that
--   dies with the app process.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS weather_alerts (
  id              UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  parcel_id       UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,

  event_type      VARCHAR(30)   NOT NULL
                  CHECK (event_type IN ('storm','frost','heatwave','heavy_rain','high_wind')),
  severity        VARCHAR(20)   NOT NULL DEFAULT 'warning'
                  CHECK (severity IN ('watch','warning','severe')),

  -- The forecast day this was raised for. Part of the unique key, so the polling
  -- job can run every half hour without raising the same storm again and again.
  forecast_date   DATE          NOT NULL,
  starts_at       TIMESTAMPTZ,
  ends_at         TIMESTAMPTZ,

  headline        VARCHAR(200)  NOT NULL,
  detail          TEXT,
  -- Crop-specific field actions from the knowledge base (FR8.9). JSONB because
  -- it is a short list rendered as-is and never queried into.
  recommendations JSONB         NOT NULL DEFAULT '[]',

  acknowledged_by UUID          REFERENCES users(id) ON DELETE SET NULL,
  acknowledged_at TIMESTAMPTZ,
  created_at      TIMESTAMPTZ   NOT NULL DEFAULT NOW(),

  UNIQUE (parcel_id, event_type, forecast_date)
);

CREATE INDEX IF NOT EXISTS idx_weather_alerts_parcel
  ON weather_alerts (parcel_id, forecast_date DESC);

-- The dashboard's "active alerts" query.
CREATE INDEX IF NOT EXISTS idx_weather_alerts_unacknowledged
  ON weather_alerts (parcel_id) WHERE acknowledged_at IS NULL;

COMMIT;
