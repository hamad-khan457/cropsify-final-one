-- =============================================================================
-- Migration 044: the language the app is shown in, per user (FR1.34)
--
--   users.lang  'en' | 'ur', or NULL for "never chosen". NULL is deliberate: the
--               default depends on the role (a worker's app opens in Urdu, the
--               landowner's and manager's in English), so the app resolves it
--               and the column only records an explicit choice. Stored on the
--               account rather than the phone so it follows a worker to a new
--               or borrowed handset.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

ALTER TABLE users ADD COLUMN IF NOT EXISTS lang VARCHAR(2);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'users_lang_check') THEN
    ALTER TABLE users ADD CONSTRAINT users_lang_check CHECK (lang IN ('en', 'ur'));
  END IF;
END $$;

COMMIT;
