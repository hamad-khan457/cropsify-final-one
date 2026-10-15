-- =============================================================================
-- Migration 023: phones that receive push notifications
--
--   One row per Firebase Cloud Messaging registration token. The token belongs to
--   the app install, not the person: when someone else signs in on the same
--   phone the row moves to them (upsert on the token), so a phone never shows
--   the previous user's notifications.
--
--   Firebase is the push transport only — sign-in stays our own JWT/bcrypt.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS device_tokens (
  token         TEXT         PRIMARY KEY,
  user_id       UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  platform      VARCHAR(10)  NOT NULL CHECK (platform IN ('android', 'ios')),
  created_at    TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
  -- Refreshed on every sign-in / app start, so stale installs can be told apart.
  last_seen_at  TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

-- notify() looks up one user's phones on every notification.
CREATE INDEX IF NOT EXISTS idx_device_tokens_user ON device_tokens (user_id);

COMMIT;
