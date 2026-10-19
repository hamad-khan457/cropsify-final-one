-- =============================================================================
-- Migration 041: why a season was closed
--
--   A landowner may now change their mind about a crop before anything has been
--   sown or irrigated (POST /plans/:id/replan). That plan ends as 'abandoned',
--   like a season given up half-way, so the record needs to say which it was:
--   a crop swapped before work began is not a failed season.
--
--   Null for plans closed before this migration, and for a plain complete or
--   abandon, which carry no reason.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

ALTER TABLE seasonal_plans ADD COLUMN IF NOT EXISTS close_reason TEXT;

COMMIT;
