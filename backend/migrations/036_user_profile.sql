-- =============================================================================
-- Migration 036: the profile a user edits about themselves
--
--   users.qualification  free text ("BSc (Hons) Agriculture", "FA, 12 years on
--                        cotton") -- shown on the profile, never used to decide
--                        anything, so it is not an enum.
--   users.photo_id       the profile picture: an `attachments` row of kind
--                        profile_photo that the same user uploaded. SET NULL so
--                        deleting the file never takes the account with it.
--
--   email_change_requests  an address the user asked to move to, waiting on the
--                        code mailed there. One row per user: asking again
--                        replaces the pending address and its code. The email on
--                        `users` is only changed once the code comes back, so a
--                        typo can never lock someone out of their account.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

ALTER TABLE users ADD COLUMN IF NOT EXISTS qualification VARCHAR(120);
ALTER TABLE users ADD COLUMN IF NOT EXISTS photo_id UUID REFERENCES attachments(id) ON DELETE SET NULL;

CREATE TABLE IF NOT EXISTS email_change_requests (
  user_id     UUID          PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  new_email   VARCHAR(255)  NOT NULL,
  otp_code    VARCHAR(6)    NOT NULL,
  attempts    SMALLINT      NOT NULL DEFAULT 0,
  expires_at  TIMESTAMPTZ   NOT NULL,
  created_at  TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

COMMIT;
