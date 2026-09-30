-- =============================================================================
-- Migration 020: the Risk Log (FR3.5)
--
--   "Every detected risk, automatic action taken, assigned manager, and
--    resolution status is logged, so they always know what the system detected
--    and what it already did."
--
--   This is the ledger the agentic claim rests on. Weather writes to it today;
--   satellite (8.3) and disease (8.4) write to the same table, which is why
--   `source` and the free-form `details` exist rather than one table per agent.
--
--   APPEND ONLY for the detection itself. There is no delete route anywhere and
--   there must never be one: a log a user can prune proves nothing. Resolution
--   fields are the single exception — FR3.5 asks for resolution status and date,
--   so closing an entry is recorded *onto* it, never by removing it.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS risk_log (
  id             UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  parcel_id      UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,

  -- Which agent found it. 'manual' is for a person filing one by hand.
  source         VARCHAR(20)   NOT NULL
                 CHECK (source IN ('satellite','weather','disease','agent','manual')),
  risk_type      VARCHAR(50)   NOT NULL,
  severity       VARCHAR(20)   NOT NULL DEFAULT 'medium'
                 CHECK (severity IN ('low','medium','high','critical')),

  detected_at    TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  headline       VARCHAR(200)  NOT NULL,
  detail         TEXT,
  -- Source-specific payload: NDVI value and affected hectares for satellite, the
  -- forecast figures for weather, the confidence score for disease. Kept as JSONB
  -- so a new agent does not need a migration to record what it saw.
  details        JSONB         NOT NULL DEFAULT '{}',

  -- What the system did on its own. The whole point of the log is that this is
  -- usually not empty (BO-10).
  action_taken   TEXT,
  task_id        UUID          REFERENCES tasks(id) ON DELETE SET NULL,
  -- Who the work went to, denormalised from the task so the log still answers
  -- "who was responsible" after a task is deleted.
  assigned_to    UUID          REFERENCES users(id) ON DELETE SET NULL,

  status         VARCHAR(20)   NOT NULL DEFAULT 'open'
                 CHECK (status IN ('open','assigned','resolved','dismissed')),
  resolved_at    TIMESTAMPTZ,
  resolved_by    UUID          REFERENCES users(id) ON DELETE SET NULL,
  resolution_note TEXT,

  -- Stops an agent that runs every half hour from logging the same anomaly
  -- forty-eight times. Composed by the caller, e.g. 'weather:heavy_rain:2026-04-02'.
  dedupe_key     VARCHAR(160),

  created_at     TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_risk_log_dedupe
  ON risk_log (parcel_id, dedupe_key) WHERE dedupe_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_risk_log_parcel
  ON risk_log (parcel_id, detected_at DESC);

-- The dashboard's "what is still outstanding" count.
CREATE INDEX IF NOT EXISTS idx_risk_log_open
  ON risk_log (parcel_id) WHERE status IN ('open','assigned');

COMMIT;
