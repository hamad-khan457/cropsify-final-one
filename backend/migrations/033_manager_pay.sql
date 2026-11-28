-- =============================================================================
-- Migration 033: manager salary — the admin's scale, salary history, payments
--
--   A manager is paid a fixed monthly salary. The admin publishes a scale of
--   parcel-area bands (0-10 acres -> Rs 30,000 ...); a new assignment's salary is
--   the band for the parcel's *measured* area, and the landowner may adjust it,
--   with a reason. What has been earned is never stored: it is computed day by
--   day from the salary in force, so a corrected salary and the pay it implies
--   cannot drift apart (the same rule migration 016 follows for worker wages).
--
--   Everything here is append-only evidence. A new scale is a new version, a
--   salary change is a new rate row, and a payment entered by mistake is voided
--   with a reason, never deleted.
--
--   Payments are records of money handed over outside the app — nothing here
--   moves money (GOAL.md: wages are calculated and shown, not disbursed).
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- manager_salary_scales — versions of the admin's scale; the latest is current.
--   bands: [{ "min_acres": 0, "max_acres": 10, "monthly_salary_pkr": 30000 }, ...]
--   ordered, contiguous, the last with max_acres null. Validated by the service.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS manager_salary_scales (
  id             UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  bands          JSONB        NOT NULL CHECK (jsonb_typeof(bands) = 'array'),
  effective_from DATE         NOT NULL,
  created_by     UUID         REFERENCES users(id) ON DELETE SET NULL,
  note           TEXT         NOT NULL CHECK (char_length(trim(note)) > 0),
  created_at     TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_manager_salary_scales_latest
  ON manager_salary_scales (created_at DESC);

-- ---------------------------------------------------------------------------
-- manager_salary_rates — the salary in force on an assignment, from a date.
--   basis 'scale': taken from a scale version and the parcel's measured area
--   (both snapshotted). basis 'landowner': set by hand, reason required.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS manager_salary_rates (
  id                 UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id      UUID          NOT NULL REFERENCES parcel_managers(id) ON DELETE CASCADE,
  monthly_salary_pkr DECIMAL(12,2) NOT NULL CHECK (monthly_salary_pkr >= 0),
  basis              VARCHAR(20)   NOT NULL CHECK (basis IN ('scale','landowner')),
  area_acres         DECIMAL(12,3),
  scale_id           UUID          REFERENCES manager_salary_scales(id) ON DELETE SET NULL,
  effective_from     DATE          NOT NULL,
  set_by             UUID          REFERENCES users(id) ON DELETE SET NULL,
  reason             TEXT,
  created_at         TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  CHECK (basis <> 'landowner' OR char_length(trim(coalesce(reason, ''))) > 0)
);

CREATE INDEX IF NOT EXISTS idx_manager_salary_rates_assignment
  ON manager_salary_rates (assignment_id, effective_from DESC, created_at DESC);

-- ---------------------------------------------------------------------------
-- manager_payments — salary handed over, as recorded by the landowner.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS manager_payments (
  id                    UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id         UUID          NOT NULL REFERENCES parcel_managers(id) ON DELETE CASCADE,
  parcel_id             UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  manager_id            UUID          NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  amount_pkr            DECIMAL(12,2) NOT NULL CHECK (amount_pkr > 0),
  paid_on               DATE          NOT NULL,
  method                VARCHAR(20)   NOT NULL
                        CHECK (method IN ('cash','bank','mobile_wallet','other')),
  note                  TEXT,
  receipt_attachment_id UUID          REFERENCES attachments(id) ON DELETE SET NULL,
  -- TRUE for the payment "Pay & remove" records: the settlement of the account.
  is_settlement         BOOLEAN       NOT NULL DEFAULT FALSE,
  recorded_by           UUID          REFERENCES users(id) ON DELETE SET NULL,
  created_at            TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  voided_at             TIMESTAMPTZ,
  voided_by             UUID          REFERENCES users(id) ON DELETE SET NULL,
  void_reason           TEXT,
  CHECK ((voided_at IS NULL) = (void_reason IS NULL))
);

CREATE INDEX IF NOT EXISTS idx_manager_payments_assignment
  ON manager_payments (assignment_id, paid_on DESC);
CREATE INDEX IF NOT EXISTS idx_manager_payments_manager
  ON manager_payments (manager_id, paid_on DESC);

-- The salary a landowner offers in an invitation, applied when it is accepted.
-- NULL means "whatever the scale gives the parcel at that moment".
ALTER TABLE manager_invitations
  ADD COLUMN IF NOT EXISTS monthly_salary_pkr DECIMAL(12,2)
  CHECK (monthly_salary_pkr IS NULL OR monthly_salary_pkr >= 0);

-- A salary receipt is an attachment like any other file.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'attachments_kind_check'
       AND pg_get_constraintdef(oid) LIKE '%salary_receipt%'
  ) THEN
    ALTER TABLE attachments DROP CONSTRAINT IF EXISTS attachments_kind_check;
    ALTER TABLE attachments ADD CONSTRAINT attachments_kind_check CHECK (
      kind IN ('task_proof', 'expense_receipt', 'parcel_document', 'profile_photo',
               'voice_message', 'support_photo', 'salary_receipt')
    );
  END IF;
END $$;

COMMIT;
