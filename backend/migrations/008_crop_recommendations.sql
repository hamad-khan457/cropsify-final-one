-- =============================================================================
-- Migration 008: crop recommendations (landowner requests to cropsify-agro-service)
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- crop_recommendations
--   `result` is the pipeline output exactly as the landowner saw it. It is never
--   recomputed, so later edits to the knowledge base, the yield training data,
--   the active model or market prices cannot change an existing plan.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS crop_recommendations (
  id                UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id           UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  parcel_id         UUID         NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  request           JSONB        NOT NULL,   -- what was sent to POST /recommend
  result            JSONB        NOT NULL,   -- what came back
  yield_model_id    INTEGER,                 -- the agro service's model version
  accepted_crop_id  VARCHAR(64),
  accepted_at       TIMESTAMPTZ,
  created_at        TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_crop_recommendations_user_id
  ON crop_recommendations (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_crop_recommendations_parcel_id
  ON crop_recommendations (parcel_id, created_at DESC);

COMMIT;
