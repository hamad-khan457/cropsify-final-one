-- =============================================================================
-- Migration 055: next-crop suggestions at the end of a season (FR2.14, M2 FE-4)
--
--   "After each season the system automatically recommends the next crop ...
--   without requiring any manual input from the landowner." Such a suggestion is
--   an ordinary crop_recommendations row — the same snapshot, accepted the same
--   way — with two things recorded about where it came from:
--
--     trigger         'landowner' (asked for one) or 'season_end' (the system did)
--     source_plan_id  the season whose end raised it
--
--   One suggestion per finished season, held by a partial unique index: the
--   rotation job retries seasons whose suggestion failed (agro service down),
--   and the index is what stops a retry racing the landowner's own close into
--   two notifications about the same field.
--
--   Accepting stays the landowner's act (FR2.14: "does not overwrite without
--   user confirmation"); nothing here creates a plan.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

ALTER TABLE crop_recommendations
  ADD COLUMN IF NOT EXISTS trigger VARCHAR(20) NOT NULL DEFAULT 'landowner';

ALTER TABLE crop_recommendations
  ADD COLUMN IF NOT EXISTS source_plan_id UUID REFERENCES seasonal_plans(id) ON DELETE SET NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'crop_recommendations_trigger_check'
  ) THEN
    ALTER TABLE crop_recommendations
      ADD CONSTRAINT crop_recommendations_trigger_check
      CHECK (trigger IN ('landowner', 'season_end'));
  END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS idx_crop_recommendations_source_plan
  ON crop_recommendations (source_plan_id) WHERE source_plan_id IS NOT NULL;

COMMIT;
