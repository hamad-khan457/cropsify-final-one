-- =============================================================================
-- Migration 064: the four farm agents
--
--   1. Disease response (ER27, M3 FE-3)   — scans.task_id
--   2. Irrigation                          — no schema: plan_activities + tasks
--   3. Disease early warning               — no schema: risk_log + tasks
--   4. Satellite recovery verification     — satellite_verifications
--
--   scans.task_id: the task a scan was taken for. A satellite investigation
--   asks the manager to scan the stressed patch; the scan is filed on that task
--   so its history shows what the disease model saw there.
--
--   satellite_verifications: one verdict per satellite risk someone closed as
--   fixed, measured on the first clear pass afterwards. The UNIQUE (risk_id) is
--   also the agent's claim — two overlapping runs cannot both judge one risk.
--   Append-only, like the Risk Log it checks: a verdict that can be edited proves
--   nothing.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

ALTER TABLE scans ADD COLUMN IF NOT EXISTS task_id UUID REFERENCES tasks(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_scans_task ON scans (task_id) WHERE task_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS satellite_verifications (
  id               UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  risk_id          UUID          NOT NULL REFERENCES risk_log(id) ON DELETE CASCADE,
  parcel_id        UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  -- The clear pass the verdict was read from. NULL only for 'unreadable' with
  -- no pass to read (no crop in the ground).
  scene_id         UUID          REFERENCES satellite_scenes(id) ON DELETE CASCADE,
  scene_date       DATE,

  outcome          VARCHAR(15)   NOT NULL
                   CHECK (outcome IN ('recovered','not_recovered','unreadable')),
  reason           TEXT          NOT NULL,

  -- What was measured: the patch when it was flagged, the same patch on this
  -- pass, and the rest of the parcel on this pass.
  baseline_ndvi    DECIMAL(4,3),
  patch_ndvi       DECIMAL(4,3),
  rest_ndvi        DECIMAL(4,3),
  patch_pixels     INTEGER,

  -- When the risk was closed (resolved, or its task approved) — the claim being checked.
  closed_at        TIMESTAMPTZ   NOT NULL,
  -- The open risk the problem continues under, when it is not recovered.
  follow_up_risk_id UUID         REFERENCES risk_log(id) ON DELETE SET NULL,

  created_at       TIMESTAMPTZ   NOT NULL DEFAULT NOW(),

  UNIQUE (risk_id)
);

CREATE INDEX IF NOT EXISTS idx_satellite_verifications_parcel
  ON satellite_verifications (parcel_id, created_at DESC);

-- Same rule as the scan treatment record (049): no UPDATE or DELETE aimed at
-- the table; a cascade from a deleted parcel or risk is allowed.
CREATE OR REPLACE FUNCTION satellite_verification_immutable() RETURNS trigger AS $$
BEGIN
  IF pg_trigger_depth() <= 1 THEN
    RAISE EXCEPTION '% is append-only (% refused)', TG_TABLE_NAME, TG_OP
      USING ERRCODE = 'insufficient_privilege';
  END IF;
  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_satellite_verifications_immutable ON satellite_verifications;
CREATE TRIGGER trg_satellite_verifications_immutable
  BEFORE UPDATE OR DELETE ON satellite_verifications
  FOR EACH ROW EXECUTE FUNCTION satellite_verification_immutable();

COMMIT;
