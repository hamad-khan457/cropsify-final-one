-- =============================================================================
-- Migration 028: Billing & plan (Free / Pro)
--
--   subscriptions holds one row per landowner who has ever paid for Pro or
--   been given Pro by an admin. No row means Free. This is the provider-neutral
--   base; how Pro is paid for (prepaid months, through Safepay) is added by 034.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS subscriptions (
  user_id                UUID         PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  plan                   VARCHAR(10)  NOT NULL DEFAULT 'free' CHECK (plan IN ('free','pro')),
  -- Pro given by an admin from the web panel, no payment involved.
  granted_by_admin       BOOLEAN      NOT NULL DEFAULT FALSE,
  created_at             TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
  updated_at             TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

COMMIT;
