-- =============================================================================
-- Migration 069: a manager pays a worker directly, as a landowner pays a manager
--
--   A wage request was always paid by the landowner. A manager can now pay one
--   worker what is owed themselves: the same request, collected on Safepay from
--   the manager and paid out by Cropsify to the worker's account (or recorded as
--   paid in cash). "Pay & remove" also takes the worker off the parcel once the
--   payment is confirmed.
--
--   paid_by         'landowner' (approves and pays) or 'manager' (pays directly)
--   settles_worker  remove the request's worker once it is paid
--
-- Idempotent: replayed on every start.
-- =============================================================================

ALTER TABLE wage_requests ADD COLUMN IF NOT EXISTS paid_by VARCHAR(10) NOT NULL DEFAULT 'landowner';
ALTER TABLE wage_requests ADD COLUMN IF NOT EXISTS settles_worker BOOLEAN NOT NULL DEFAULT FALSE;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'wage_requests_paid_by_check') THEN
    ALTER TABLE wage_requests ADD CONSTRAINT wage_requests_paid_by_check
      CHECK (paid_by IN ('landowner','manager'));
  END IF;
END $$;
