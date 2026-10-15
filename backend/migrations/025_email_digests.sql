-- =============================================================================
-- Migration 025: the 7 PM daily email summary
--
--   One row per user per (Pakistani) day a summary was emailed. The primary
--   key is what makes the job safe to run every half hour and to retry after a
--   partial run: a user who already got today's summary is skipped, and the
--   last row's sent_at is where the next summary starts counting from.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS email_digests (
  user_id      UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  digest_date  DATE         NOT NULL,
  item_count   INTEGER      NOT NULL CHECK (item_count >= 0),
  sent_at      TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, digest_date)
);

COMMIT;
