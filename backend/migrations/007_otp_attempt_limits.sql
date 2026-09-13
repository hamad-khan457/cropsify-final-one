-- =============================================================================
-- Migration 007: Cap OTP guessing
--
-- otps.attempts existed but was never enforced, and pending_registrations had
-- no counter at all -- so a 6-digit code could be guessed without limit. This
-- adds the missing column; the service enforces the cap on both paths.
-- =============================================================================

BEGIN;

ALTER TABLE pending_registrations
  ADD COLUMN IF NOT EXISTS attempts SMALLINT NOT NULL DEFAULT 0;

COMMIT;
