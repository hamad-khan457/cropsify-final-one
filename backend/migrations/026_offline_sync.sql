-- =============================================================================
-- Migration 026: offline sync
--
--   The app queues field work while there is no signal and sends it when the
--   connection returns. Two things make that safe:
--
--   idempotency_keys — every queued request carries a client-made key. If the
--     first attempt reached the server but the reply was lost (a common way for
--     a rural connection to fail), the retry gets the stored reply instead of
--     creating a second check-in, expense or message.
--
--   attendance.recorded_offline — a check-in queued at 7:00 and delivered at
--     11:00 keeps the phone's 7:00, but only within 48 hours and never in the
--     future, with the server's own receive time kept beside it and the record
--     marked so the manager can see it and override it (FR1.30).
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS idempotency_keys (
  user_id      UUID          NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  key          UUID          NOT NULL,
  method       VARCHAR(10)   NOT NULL,
  path         TEXT          NOT NULL,
  status_code  SMALLINT      NOT NULL,
  response     JSONB         NOT NULL,
  created_at   TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, key)
);

-- Pruning reads by age.
CREATE INDEX IF NOT EXISTS idx_idempotency_keys_created ON idempotency_keys (created_at);

ALTER TABLE attendance ADD COLUMN IF NOT EXISTS recorded_offline BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE attendance ADD COLUMN IF NOT EXISTS check_in_received_at TIMESTAMPTZ;
ALTER TABLE attendance ADD COLUMN IF NOT EXISTS check_out_received_at TIMESTAMPTZ;

COMMIT;
