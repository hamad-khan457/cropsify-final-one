-- =============================================================================
-- Migration 027: signed-in devices ("Security & devices")
--
--   A session is one sign-in on one phone. Refresh tokens rotate on every
--   refresh, so each new row carries the session forward — the same session_id,
--   when it started, the phone's name and approximate location — instead of
--   starting a nameless row each time. That is what lets the app list "Samsung
--   Galaxy A51 · Islamabad · logged in 12 Oct, 8:04 AM" and log a phone out.
--
--   device_tokens.session_id ties a phone's push registration to its sign-in,
--   so logging that phone out also stops its notifications.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

ALTER TABLE refresh_tokens ADD COLUMN IF NOT EXISTS session_id         UUID;
ALTER TABLE refresh_tokens ADD COLUMN IF NOT EXISTS session_started_at TIMESTAMPTZ;
ALTER TABLE refresh_tokens ADD COLUMN IF NOT EXISTS last_used_at       TIMESTAMPTZ;
ALTER TABLE refresh_tokens ADD COLUMN IF NOT EXISTS device_name        VARCHAR(120);
ALTER TABLE refresh_tokens ADD COLUMN IF NOT EXISTS location           VARCHAR(160);
ALTER TABLE refresh_tokens ADD COLUMN IF NOT EXISTS location_source    VARCHAR(10);

-- Rows from before this migration: each was its own sign-in.
UPDATE refresh_tokens SET session_id = id WHERE session_id IS NULL;
UPDATE refresh_tokens SET session_started_at = created_at WHERE session_started_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_refresh_tokens_session ON refresh_tokens (user_id, session_id);
CREATE INDEX IF NOT EXISTS idx_refresh_tokens_session_live
  ON refresh_tokens (session_id) WHERE NOT is_revoked;

ALTER TABLE device_tokens ADD COLUMN IF NOT EXISTS session_id UUID;
CREATE INDEX IF NOT EXISTS idx_device_tokens_session ON device_tokens (session_id);

COMMIT;
