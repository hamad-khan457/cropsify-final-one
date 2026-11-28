-- =============================================================================
-- Migration 029: what the crop advisory and the history need from a weather day
--
--   weather_forecasts already holds one row per parcel per Pakistani day. It now
--   also holds days that have passed, because the advisory's water balance needs
--   what actually fell last week and FR8.6 needs two years of it:
--
--     source = 'forecast'  from the forecast API — future days, plus the last
--                          seven days it reports as observed (`past_days`)
--     source = 'archive'   from the Open-Meteo archive (ERA5 reanalysis), the
--                          backfill job's two years of history
--
--   A day with forecast_date before today is a record of what happened, not a
--   forecast — forecastFor() already reads from today onward only.
--
--   et0_mm  FAO-56 reference evapotranspiration for the day. Crop water use is
--           ET0 × Kc for the crop's stage — the basis of the irrigation advice.
--   mean_c  the day's mean temperature (the archive reports it directly).
--   hourly  daylight hours 06:00–18:00: wind, rain chance and rain per hour. A
--           spray window is a few calm hours, and a day's maximum wind hides them.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

ALTER TABLE weather_forecasts ADD COLUMN IF NOT EXISTS et0_mm DECIMAL(5,2);
ALTER TABLE weather_forecasts ADD COLUMN IF NOT EXISTS mean_c DECIMAL(5,2);
ALTER TABLE weather_forecasts ADD COLUMN IF NOT EXISTS hourly JSONB;
ALTER TABLE weather_forecasts ADD COLUMN IF NOT EXISTS source VARCHAR(20) NOT NULL DEFAULT 'forecast'
  CHECK (source IN ('forecast', 'archive'));

-- The backfill job resumes from the last archived day.
CREATE INDEX IF NOT EXISTS idx_weather_forecast_archive
  ON weather_forecasts (parcel_id, forecast_date DESC) WHERE source = 'archive';

COMMIT;
