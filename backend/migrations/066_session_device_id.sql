-- =============================================================================
-- Migration 066: which phone a session is on (Security & devices)
--
--   device_id is a random id the app makes once per install and sends with
--   every sign-in. A new sign-in from the same phone replaces that account's
--   older sessions on it, so signing in four times on one Redmi lists one
--   Redmi, not four. Rows from before this migration have none.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

ALTER TABLE refresh_tokens ADD COLUMN IF NOT EXISTS device_id VARCHAR(64);

CREATE INDEX IF NOT EXISTS idx_refresh_tokens_device_live
  ON refresh_tokens (user_id, device_id) WHERE NOT is_revoked;

COMMIT;
