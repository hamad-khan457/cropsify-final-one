-- =============================================================================
-- Migration 037: a password reset asked for from inside the app
--
--   "Forgot password?" on the change-password screen sends the same reset link
--   as the sign-in screen. A reset normally signs every device out, which would
--   throw the user out of the very screen they came from. When the reset is
--   asked for by a signed-in phone, its session is recorded here and spared:
--   every *other* device is still signed out.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

ALTER TABLE password_resets ADD COLUMN IF NOT EXISTS keep_session_id UUID;

COMMIT;
