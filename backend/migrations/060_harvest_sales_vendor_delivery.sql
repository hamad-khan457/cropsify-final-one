-- =============================================================================
-- Migration 060: harvest sales and vendor delivery (SRS M7 FE-4, FE-5)
--
--   harvest_sales   what a crop cycle actually earned (FE-4). One row per sale of
--                   a seasonal plan's harvest: quantity in 40 kg units, the price
--                   per 40 kg, and the amount, which the server computes - a client
--                   never states what a sale came to. A crop cycle's profit and
--                   loss is these sales minus its approved expenses; until a sale is
--                   recorded, the plan's own projection stands in, labelled so.
--
--   expenses.delivered_on_time   the manager's answer, when an expense names a
--                   vendor, to "was it delivered on time?" (FE-5). NULL is "not
--                   answered", which is not the same as "no".
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS harvest_sales (
  id                  UUID           PRIMARY KEY DEFAULT gen_random_uuid(),
  plan_id             UUID           NOT NULL REFERENCES seasonal_plans(id) ON DELETE CASCADE,
  parcel_id           UUID           NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  recorded_by         UUID           REFERENCES users(id) ON DELETE SET NULL,
  quantity_40kg       DECIMAL(12,2)  NOT NULL,
  price_pkr_per_40kg  DECIMAL(12,2)  NOT NULL,
  amount_pkr          DECIMAL(14,2)  NOT NULL,
  buyer               VARCHAR(150),
  sold_on             DATE           NOT NULL,
  created_at          TIMESTAMPTZ    NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_harvest_sales_plan ON harvest_sales (plan_id);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'harvest_sales_amounts_check') THEN
    ALTER TABLE harvest_sales ADD CONSTRAINT harvest_sales_amounts_check
      CHECK (quantity_40kg > 0 AND price_pkr_per_40kg > 0 AND amount_pkr > 0);
  END IF;
END $$;

ALTER TABLE expenses ADD COLUMN IF NOT EXISTS delivered_on_time BOOLEAN;

COMMIT;
