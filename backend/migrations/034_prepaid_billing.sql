-- =============================================================================
-- Migration 034: Pro bought one prepaid month at a time
--
--   Pro is a date: paid_until. Each payment the gateway (Safepay) confirms
--   moves it 30 days on, from today or from the current end date, whichever is
--   later. Pro is in force while paid_until is ahead. Nothing renews by itself.
--
--   payments is one row per attempt. The server makes the reference and the
--   amount; a row leaves 'pending' at most once, and only that change moves
--   paid_until (billing.repository.settlePayment), so a payment settled twice
--   — by the app's refresh, the return page, a webhook or the job — counts once.
--
--   Earlier builds charged through Stripe; their columns and stripe_events are
--   dropped here. migrate.js replays every file on each run, so this must stay
--   idempotent.
-- =============================================================================

BEGIN;

ALTER TABLE subscriptions ADD COLUMN IF NOT EXISTS paid_until           TIMESTAMPTZ;
-- The paid_until a reminder / an "ended" notice was sent for, so each is sent
-- once per paid period however often the job runs.
ALTER TABLE subscriptions ADD COLUMN IF NOT EXISTS reminded_for         TIMESTAMPTZ;
ALTER TABLE subscriptions ADD COLUMN IF NOT EXISTS expired_notified_for TIMESTAMPTZ;

-- A Stripe-era row keeps the period it had paid for.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns
              WHERE table_name = 'subscriptions' AND column_name = 'current_period_end') THEN
    UPDATE subscriptions
       SET paid_until = current_period_end
     WHERE paid_until IS NULL AND plan = 'pro' AND status IN ('active','trialing');
  END IF;
END $$;

ALTER TABLE subscriptions DROP COLUMN IF EXISTS status;
ALTER TABLE subscriptions DROP COLUMN IF EXISTS stripe_customer_id;
ALTER TABLE subscriptions DROP COLUMN IF EXISTS stripe_subscription_id;
ALTER TABLE subscriptions DROP COLUMN IF EXISTS current_period_end;
ALTER TABLE subscriptions DROP COLUMN IF EXISTS cancel_at_period_end;
ALTER TABLE subscriptions DROP COLUMN IF EXISTS card_brand;
ALTER TABLE subscriptions DROP COLUMN IF EXISTS card_last4;
DROP TABLE IF EXISTS stripe_events;

CREATE INDEX IF NOT EXISTS idx_subscriptions_paid_until
  ON subscriptions (paid_until) WHERE paid_until IS NOT NULL;

CREATE TABLE IF NOT EXISTS payments (
  id                UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id           UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  -- Ours: the order id sent to the gateway, and the key in the return URL.
  txn_ref_no        VARCHAR(20)  NOT NULL UNIQUE,
  -- The gateway's own reference — Safepay's tracker (track_…) — which the
  -- server looks the payment up by.
  provider_ref      VARCHAR(80),
  amount_pkr        INTEGER      NOT NULL CHECK (amount_pkr > 0),
  status            VARCHAR(10)  NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','paid','failed')),
  -- The gateway's latest word on it (Safepay's tracker state), verbatim.
  response_code     VARCHAR(40),
  response_message  TEXT,
  -- The paid_until this payment produced; set when it is settled as paid.
  paid_until_after  TIMESTAMPTZ,
  created_at        TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
  completed_at      TIMESTAMPTZ
);

-- A payments table from an earlier run of this file predates these.
ALTER TABLE payments ADD COLUMN IF NOT EXISTS provider_ref VARCHAR(80);
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns
              WHERE table_name = 'payments' AND column_name = 'response_code'
                AND character_maximum_length < 40) THEN
    ALTER TABLE payments ALTER COLUMN response_code TYPE VARCHAR(40);
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_payments_user ON payments (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_payments_pending ON payments (created_at) WHERE status = 'pending';
CREATE UNIQUE INDEX IF NOT EXISTS idx_payments_provider_ref
  ON payments (provider_ref) WHERE provider_ref IS NOT NULL;

COMMIT;
