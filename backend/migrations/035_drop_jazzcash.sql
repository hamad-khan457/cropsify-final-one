-- =============================================================================
-- Migration 035: JazzCash removed
--
--   An earlier build charged Pro through JazzCash's Mobile Wallet API and kept
--   a masked wallet number, JazzCash's retrieval reference and which gateway
--   took each payment. Safepay replaced it; these columns are no longer written
--   or read. On a fresh database this file does nothing.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

ALTER TABLE payments      DROP COLUMN IF EXISTS gateway;
ALTER TABLE payments      DROP COLUMN IF EXISTS wallet_label;
ALTER TABLE payments      DROP COLUMN IF EXISTS retrieval_ref;
ALTER TABLE subscriptions DROP COLUMN IF EXISTS wallet_label;
ALTER TABLE subscriptions DROP COLUMN IF EXISTS paid_via;

COMMIT;
