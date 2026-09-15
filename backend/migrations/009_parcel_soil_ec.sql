-- =============================================================================
-- Migration 009: soil salinity on parcels
--   Electrical conductivity (dS/m) from the farmer's soil report. The crop
--   recommender penalises crops whose salinity threshold it exceeds.
-- =============================================================================

BEGIN;

ALTER TABLE parcels ADD COLUMN IF NOT EXISTS soil_ec_ds_m DECIMAL(6,2);

COMMIT;
