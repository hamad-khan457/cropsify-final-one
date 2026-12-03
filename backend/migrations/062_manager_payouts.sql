-- =============================================================================
-- Migration 062: paying a manager through Cropsify (demo, sandbox money)
--
--   The marketplace model (Daraz, Foodpanda): the landowner pays Cropsify, and
--   Cropsify pays the manager out to the wallet or bank account the manager
--   gave. Two legs, each with its own provider and its own status:
--
--     collection  landowner -> Cropsify   Safepay hosted checkout (sandbox)
--     payout      Cropsify  -> manager    payout.provider.js (sandbox rail)
--
--   A transfer whose payout cannot finish by itself raises an issue the admin
--   resolves from the web panel: retry, pay manually with a slip, or confirm
--   it was delivered. Every step is written to manager_transfer_events, so the
--   timeline the admin reads is the record, not a reconstruction.
--
--   Also here: payout accounts (the manager's wallet / IBAN, encrypted like a
--   CNIC) and expenses a manager paid from their own pocket, which become money
--   owed back to them once approved.
--
--   Real-money disbursement stays a non-goal (GOAL.md): both providers run in
--   sandbox. migrate.js replays every file on each run, so this is idempotent.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- payout_accounts — where a manager's money goes. A change is a new row; the
--   old one is kept (replaced_at), so a payout can always show which account
--   it was sent to. account_number is AES-GCM ciphertext (pii.utils).
--   usable_from: a changed account waits out a safety hold before money goes
--   to it — the defence against someone who got into the account changing it.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS payout_accounts (
  id              UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id         UUID          NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  method          VARCHAR(20)   NOT NULL CHECK (method IN ('easypaisa','jazzcash','raast','bank')),
  account_title   VARCHAR(100)  NOT NULL CHECK (char_length(trim(account_title)) >= 3),
  account_number  TEXT          NOT NULL,
  account_last4   VARCHAR(4)    NOT NULL,
  bank_name       VARCHAR(80),
  usable_from     TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  is_current      BOOLEAN       NOT NULL DEFAULT TRUE,
  created_at      TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  replaced_at     TIMESTAMPTZ
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_payout_accounts_current
  ON payout_accounts (user_id) WHERE is_current;

-- ---------------------------------------------------------------------------
-- manager_transfers — one payment from a landowner to a manager through
--   Cropsify. The server sets every amount: salary owed (manager.pay) plus
--   approved own-pocket expenses not yet repaid.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS manager_transfers (
  id                  UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  -- Ours: the order id Safepay sees and the key in the return URL.
  ref                 VARCHAR(20)   NOT NULL UNIQUE,
  assignment_id       UUID          NOT NULL REFERENCES parcel_managers(id) ON DELETE CASCADE,
  parcel_id           UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  owner_id            UUID          NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  manager_id          UUID          NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  -- 'settlement' also removes the manager once the landowner has paid.
  kind                VARCHAR(12)   NOT NULL CHECK (kind IN ('payment','settlement')),
  salary_pkr          DECIMAL(12,2) NOT NULL DEFAULT 0 CHECK (salary_pkr >= 0),
  reimbursement_pkr   DECIMAL(12,2) NOT NULL DEFAULT 0 CHECK (reimbursement_pkr >= 0),
  amount_pkr          DECIMAL(12,2) NOT NULL CHECK (amount_pkr > 0),

  -- Leg 1: landowner -> Cropsify (Safepay).
  collect_status      VARCHAR(10)   NOT NULL DEFAULT 'pending'
                      CHECK (collect_status IN ('pending','paid','failed')),
  collect_ref         VARCHAR(80),
  collect_code        VARCHAR(40),
  collect_message     TEXT,
  collected_at        TIMESTAMPTZ,

  -- Leg 2: Cropsify -> manager (payout provider).
  --   waiting     the landowner has not paid yet
  --   queued      due to be sent at next_attempt_at
  --   on_hold     no usable account yet (none, or a new one in its safety hold)
  --   processing  the provider took it and has not finished
  --   sent        the provider confirmed it reached the account
  --   failed      it could not be sent; an issue is open
  --   manual      an admin paid it by hand (manual_reference, slip)
  --   cancelled   the landowner never paid, so there is nothing to send
  payout_status       VARCHAR(12)   NOT NULL DEFAULT 'waiting'
                      CHECK (payout_status IN ('waiting','queued','on_hold','processing',
                                               'sent','failed','manual','cancelled')),
  payout_account_id   UUID          REFERENCES payout_accounts(id) ON DELETE SET NULL,
  payout_provider     VARCHAR(20),
  payout_ref          VARCHAR(80),
  payout_code         VARCHAR(40),
  payout_message      TEXT,
  payout_attempts     INTEGER       NOT NULL DEFAULT 0,
  next_attempt_at     TIMESTAMPTZ,
  sent_at             TIMESTAMPTZ,

  -- The manager's word on it.
  received_at         TIMESTAMPTZ,
  disputed_at         TIMESTAMPTZ,
  dispute_note        TEXT,

  -- Something a person has to look at. Open while issue_resolved_at is null.
  issue               VARCHAR(20)
                      CHECK (issue IN ('payout_failed','no_account','not_received','late_payment')),
  issue_opened_at     TIMESTAMPTZ,
  issue_resolved_at   TIMESTAMPTZ,
  resolved_by         UUID          REFERENCES users(id) ON DELETE SET NULL,
  resolution          VARCHAR(24)
                      CHECK (resolution IN ('retried','manual_payment','confirmed_delivered','auto_retried')),
  resolution_note     TEXT,
  manual_reference    VARCHAR(80),
  manual_slip_id      UUID          REFERENCES attachments(id) ON DELETE SET NULL,

  created_at          TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  updated_at          TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  CHECK (amount_pkr = salary_pkr + reimbursement_pkr)
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_manager_transfers_collect_ref
  ON manager_transfers (collect_ref) WHERE collect_ref IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_manager_transfers_assignment
  ON manager_transfers (assignment_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_manager_transfers_manager
  ON manager_transfers (manager_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_manager_transfers_pending
  ON manager_transfers (created_at) WHERE collect_status = 'pending';
CREATE INDEX IF NOT EXISTS idx_manager_transfers_due
  ON manager_transfers (next_attempt_at) WHERE payout_status IN ('queued','on_hold','processing');
CREATE INDEX IF NOT EXISTS idx_manager_transfers_issue
  ON manager_transfers (issue_opened_at) WHERE issue IS NOT NULL AND issue_resolved_at IS NULL;

-- ---------------------------------------------------------------------------
-- manager_transfer_events — the timeline. Append-only.
--   actor: who did it — system, landowner, manager, admin, safepay, payout.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS manager_transfer_events (
  id           BIGSERIAL     PRIMARY KEY,
  transfer_id  UUID          NOT NULL REFERENCES manager_transfers(id) ON DELETE CASCADE,
  actor        VARCHAR(12)   NOT NULL
               CHECK (actor IN ('system','landowner','manager','admin','safepay','payout')),
  actor_id     UUID          REFERENCES users(id) ON DELETE SET NULL,
  event        VARCHAR(40)   NOT NULL,
  message      TEXT,
  detail       JSONB,
  created_at   TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_manager_transfer_events_transfer
  ON manager_transfer_events (transfer_id, id);

-- ---------------------------------------------------------------------------
-- Salary paid through Cropsify is a salary payment like any other, with the
-- transfer it came from.
-- ---------------------------------------------------------------------------
ALTER TABLE manager_payments
  ADD COLUMN IF NOT EXISTS transfer_id UUID REFERENCES manager_transfers(id) ON DELETE SET NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'manager_payments_method_check'
       AND pg_get_constraintdef(oid) LIKE '%cropsify%'
  ) THEN
    ALTER TABLE manager_payments DROP CONSTRAINT IF EXISTS manager_payments_method_check;
    ALTER TABLE manager_payments ADD CONSTRAINT manager_payments_method_check
      CHECK (method IN ('cash','bank','mobile_wallet','other','cropsify'));
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- Expenses a manager paid from their own pocket. Approved, they are owed back.
--   reimbursement_transfer_id: the in-app payment carrying it (reserved while
--   that checkout is open, released if it fails). reimbursed_at: repaid.
-- ---------------------------------------------------------------------------
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS paid_by_submitter BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS reimbursement_transfer_id UUID
  REFERENCES manager_transfers(id) ON DELETE SET NULL;
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS reimbursed_at TIMESTAMPTZ;
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS reimbursed_method VARCHAR(20);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'expenses_reimbursed_method_check') THEN
    ALTER TABLE expenses ADD CONSTRAINT expenses_reimbursed_method_check
      CHECK (reimbursed_method IS NULL
             OR reimbursed_method IN ('cash','bank','mobile_wallet','other','cropsify'));
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_expenses_to_reimburse
  ON expenses (parcel_id, submitted_by)
  WHERE paid_by_submitter AND status = 'approved' AND reimbursed_at IS NULL;

-- ---------------------------------------------------------------------------
-- A payout slip: the admin's proof of a payment made by hand.
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'attachments_kind_check'
       AND pg_get_constraintdef(oid) LIKE '%payout_slip%'
  ) THEN
    ALTER TABLE attachments DROP CONSTRAINT IF EXISTS attachments_kind_check;
    ALTER TABLE attachments ADD CONSTRAINT attachments_kind_check CHECK (
      kind IN ('task_proof', 'expense_receipt', 'parcel_document', 'profile_photo',
               'voice_message', 'support_photo', 'salary_receipt', 'treatment_photo',
               'payout_slip')
    );
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- The admin's payout actions are audited like every other admin action.
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'admin_audit_log_action_check'
       AND pg_get_constraintdef(oid) LIKE '%payout.manual%'
  ) THEN
    ALTER TABLE admin_audit_log DROP CONSTRAINT IF EXISTS admin_audit_log_action_check;
    ALTER TABLE admin_audit_log ADD CONSTRAINT admin_audit_log_action_check CHECK (
      action IN ('user.deactivate','user.activate','user.recovery','plan.grant','plan.revoke',
                 'salary_scale.publish',
                 'moderation.dismiss','moderation.warn','moderation.hide',
                 'moderation.uphold','moderation.overturn',
                 'setting.update',
                 'announcement.publish','announcement.end',
                 'export.download','report_schedule.create','report_schedule.disable',
                 'payout.retry','payout.manual','payout.resolve')
    );
  END IF;
END $$;

COMMIT;
