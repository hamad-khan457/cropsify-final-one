-- =============================================================================
-- Migration 005: Scan History
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- scans  (disease-detection results, one row per /scan/predict call)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS scans (
  id          UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     UUID          NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  parcel_id   UUID          REFERENCES parcels(id) ON DELETE SET NULL,
  disease     VARCHAR(150)  NOT NULL,
  raw_label   VARCHAR(150)  NOT NULL,
  confidence  DECIMAL(5,2)  NOT NULL,
  status      VARCHAR(10)   NOT NULL CHECK (status IN ('healthy','warning','danger')),
  top5        JSONB,
  created_at  TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_scans_user_id   ON scans(user_id);
CREATE INDEX IF NOT EXISTS idx_scans_parcel_id ON scans(parcel_id);

COMMIT;
