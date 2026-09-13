-- =============================================================================
-- Migration 006: Record which crop was selected for on-device scans
-- =============================================================================

BEGIN;

ALTER TABLE scans ADD COLUMN IF NOT EXISTS crop VARCHAR(30);

COMMIT;
