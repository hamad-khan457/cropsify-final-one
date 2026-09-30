-- =============================================================================
-- Migration 015: expenses, budgets and vendors
--
--   The money side of the accountability triangle: work done (tasks), money spent
--   (here), both with photo evidence and both approved by the landowner.
--
--   Note what is NOT here: no `spent` column on budgets. Utilisation is summed
--   from approved expenses on demand. A stored running total drifts the first
--   time an approval is reversed or a row is deleted, and a budget figure that
--   disagrees with the expenses behind it is worse than no figure at all.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- vendors  (FR7.5 — pricing history per supplier)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS vendors (
  id             UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  -- The landowner's own supplier list, shared with whoever manages their parcels.
  owner_id       UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  name           VARCHAR(150) NOT NULL,
  phone          VARCHAR(20),
  payment_terms  VARCHAR(100),
  notes          TEXT,
  is_active      BOOLEAN      NOT NULL DEFAULT TRUE,
  created_at     TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_vendors_owner ON vendors (owner_id) WHERE is_active;

-- ---------------------------------------------------------------------------
-- budgets  (FR7.3 — allocated per parcel, per season)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS budgets (
  id                  UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  parcel_id           UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  -- Free text rather than an enum: a season here is "Rabi 2026-27" the way the
  -- landowner writes it, and the set is not ours to fix.
  season              VARCHAR(40)   NOT NULL,
  amount_pkr          DECIMAL(12,2) NOT NULL CHECK (amount_pkr > 0),
  -- FR7.4 defaults the warning to 80%; FR7.3 paints the bar red at 85%.
  alert_threshold_pct SMALLINT      NOT NULL DEFAULT 80
                      CHECK (alert_threshold_pct BETWEEN 1 AND 100),
  created_by          UUID          REFERENCES users(id) ON DELETE SET NULL,
  is_active           BOOLEAN       NOT NULL DEFAULT TRUE,
  created_at          TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  updated_at          TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

-- One live budget per parcel per season. Partial, so a closed budget does not
-- block setting a new one for the same season after a correction.
CREATE UNIQUE INDEX IF NOT EXISTS idx_budgets_active_parcel_season
  ON budgets (parcel_id, season) WHERE is_active;

CREATE INDEX IF NOT EXISTS idx_budgets_parcel ON budgets (parcel_id) WHERE is_active;

-- ---------------------------------------------------------------------------
-- expenses
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS expenses (
  id                    UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  parcel_id             UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  budget_id             UUID          REFERENCES budgets(id) ON DELETE SET NULL,
  submitted_by          UUID          REFERENCES users(id) ON DELETE SET NULL,

  category              VARCHAR(30)   NOT NULL
                        CHECK (category IN ('fertiliser','pesticide','seed','labour',
                                            'irrigation','machinery','transport','other')),
  amount_pkr            DECIMAL(12,2) NOT NULL CHECK (amount_pkr > 0),
  description           TEXT          NOT NULL,

  -- CON-9 and FR7.12: no receipt, no claim. Nullable in the column because the
  -- attachment can be deleted later, but required at submission by the service —
  -- a claim that arrived without evidence must never be creatable.
  receipt_attachment_id UUID          REFERENCES attachments(id) ON DELETE SET NULL,
  vendor_id             UUID          REFERENCES vendors(id) ON DELETE SET NULL,

  status                VARCHAR(20)   NOT NULL DEFAULT 'pending'
                        CHECK (status IN ('pending','approved','rejected')),
  reviewed_by           UUID          REFERENCES users(id) ON DELETE SET NULL,
  reviewed_at           TIMESTAMPTZ,
  review_note           TEXT,

  -- FR7.13 / ER23: flagged for the landowner's attention, never blocked. A real
  -- second delivery of the same fertiliser on the same day is not fraud.
  is_possible_duplicate BOOLEAN       NOT NULL DEFAULT FALSE,
  duplicate_of          UUID          REFERENCES expenses(id) ON DELETE SET NULL,

  -- FR7.14 / ER22: the server's clock, never the device's. A phone's date is
  -- settable by hand, so a client-supplied timestamp is a claim, not a record.
  submitted_at          TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  updated_at            TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_expenses_parcel  ON expenses (parcel_id, submitted_at DESC);
CREATE INDEX IF NOT EXISTS idx_expenses_status  ON expenses (status, submitted_at DESC);
CREATE INDEX IF NOT EXISTS idx_expenses_budget  ON expenses (budget_id) WHERE status = 'approved';

-- The duplicate check: same parcel and category within the last few days.
CREATE INDEX IF NOT EXISTS idx_expenses_duplicate_probe
  ON expenses (parcel_id, category, submitted_at DESC);

COMMIT;
