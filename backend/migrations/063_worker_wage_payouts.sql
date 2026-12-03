-- =============================================================================
-- Migration 063: paying workers through Cropsify (demo, sandbox money)
--
--   The same marketplace model as manager payouts (062), for a whole crew at
--   once:
--
--     1. The manager asks for a period's wages. The server works out each
--        worker's pay from attendance; the manager only chooses, per worker,
--        Cropsify or cash, and may add a bonus or deduction with a reason.
--     2. That is one wage request for the landowner, like an expense receipt.
--     3. The landowner approves and pays the Cropsify part once, through
--        Safepay (collection leg — one checkout for the whole batch).
--     4. Cropsify pays each worker separately (payout leg — one per line),
--        with the manager engine's rule: one try, wait, check, one retry,
--        then the admin. Cash lines are paid by the manager by hand.
--     5. The worker confirms "received" in their own app.
--
--   A worker's payout account is confirmed with a code sent by SMS to the
--   worker's own phone before it can receive money (payout_account_requests),
--   and an account number another user also uses is held for the admin.
--
--   Real-money disbursement stays a non-goal (GOAL.md). migrate.js replays
--   every file on each run, so this is idempotent.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- payout_accounts: a lookup fingerprint (keyed HMAC of the number, like
--   cnic_hash) so two users with the same wallet can be found without
--   decrypting anything, and how the account was confirmed.
-- ---------------------------------------------------------------------------
ALTER TABLE payout_accounts ADD COLUMN IF NOT EXISTS fingerprint  VARCHAR(64);
ALTER TABLE payout_accounts ADD COLUMN IF NOT EXISTS verified_via VARCHAR(12);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'payout_accounts_verified_via_check') THEN
    ALTER TABLE payout_accounts ADD CONSTRAINT payout_accounts_verified_via_check
      CHECK (verified_via IS NULL OR verified_via IN ('first','password','sms_code'));
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_payout_accounts_fingerprint
  ON payout_accounts (fingerprint) WHERE is_current AND fingerprint IS NOT NULL;

-- ---------------------------------------------------------------------------
-- payout_account_requests: an account a worker typed, waiting for the code
--   texted to their phone. Only a confirmed request becomes a payout account.
--   code_hash: sha256 of "<id>:<code>"; the code itself is never stored.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS payout_account_requests (
  id              UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id         UUID          NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  method          VARCHAR(20)   NOT NULL CHECK (method IN ('easypaisa','jazzcash','raast','bank')),
  account_title   VARCHAR(100)  NOT NULL,
  account_number  TEXT          NOT NULL,
  account_last4   VARCHAR(4)    NOT NULL,
  bank_name       VARCHAR(80),
  fingerprint     VARCHAR(64)   NOT NULL,
  code_hash       VARCHAR(64)   NOT NULL,
  sent_to_last4   VARCHAR(4),
  attempts        INTEGER       NOT NULL DEFAULT 0,
  expires_at      TIMESTAMPTZ   NOT NULL,
  used_at         TIMESTAMPTZ,
  created_at      TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_payout_account_requests_user
  ON payout_account_requests (user_id, created_at DESC);

-- ---------------------------------------------------------------------------
-- wage_requests: one period's wages for the workers of one parcel, asked by
--   the manager, approved and paid by the landowner. Every amount is the
--   server's (attendance x daily wage, plus reasoned adjustments).
--
--   status          submitted -> approved | rejected | withdrawn
--   collect_status  the Safepay checkout for the Cropsify part (NULL until
--                   the landowner pays; a cash-only request never has one)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS wage_requests (
  id                UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  ref               VARCHAR(20)   NOT NULL UNIQUE,
  parcel_id         UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  owner_id          UUID          NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  manager_id        UUID          NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  period_start      DATE          NOT NULL,
  period_end        DATE          NOT NULL,
  note              TEXT,
  cropsify_pkr      DECIMAL(12,2) NOT NULL DEFAULT 0 CHECK (cropsify_pkr >= 0),
  cash_pkr          DECIMAL(12,2) NOT NULL DEFAULT 0 CHECK (cash_pkr >= 0),
  total_pkr         DECIMAL(12,2) NOT NULL CHECK (total_pkr > 0),
  status            VARCHAR(12)   NOT NULL DEFAULT 'submitted'
                    CHECK (status IN ('submitted','approved','rejected','withdrawn')),
  decided_at        TIMESTAMPTZ,
  reject_reason     TEXT,

  -- Leg 1: landowner -> Cropsify (Safepay), for cropsify_pkr.
  --   checkout_ref is our order id for the current checkout (a new one per try);
  --   old_trackers keeps replaced Safepay trackers so a late payment is caught.
  checkout_ref      VARCHAR(20)   UNIQUE,
  collect_status    VARCHAR(10)   CHECK (collect_status IN ('pending','paid','failed')),
  collect_ref       VARCHAR(80),
  collect_code      VARCHAR(40),
  collect_message   TEXT,
  checkout_opened_at TIMESTAMPTZ,
  collected_at      TIMESTAMPTZ,
  old_trackers      TEXT[]        NOT NULL DEFAULT '{}',

  -- Money that arrived for a checkout already replaced: the admin's to sort out.
  issue             VARCHAR(20)   CHECK (issue IN ('late_payment')),
  issue_opened_at   TIMESTAMPTZ,
  issue_resolved_at TIMESTAMPTZ,
  resolved_by       UUID          REFERENCES users(id) ON DELETE SET NULL,
  resolution_note   TEXT,

  created_at        TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  updated_at        TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  CHECK (period_end >= period_start),
  CHECK (total_pkr = cropsify_pkr + cash_pkr)
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_wage_requests_collect_ref
  ON wage_requests (collect_ref) WHERE collect_ref IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_wage_requests_owner   ON wage_requests (owner_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_wage_requests_manager ON wage_requests (manager_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_wage_requests_parcel  ON wage_requests (parcel_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_wage_requests_pending
  ON wage_requests (checkout_opened_at) WHERE collect_status = 'pending';

-- ---------------------------------------------------------------------------
-- wage_request_lines: one worker's pay in a request — the breakdown the
--   landowner approves — and that worker's own payout leg. The payout columns
--   have the same names and meanings as manager_transfers, so one payout step
--   (payout.leg.js) moves both.
--
--   pay_method 'cash': paid by the manager by hand (cash_due -> cash_paid),
--   never part of the Safepay checkout.
--   account_flags: what was wrong with the worker's account when the manager
--   asked (shared with another user, another user's phone) — shown to the
--   landowner before approving. A flagged account is held for the admin at
--   payout time until flag_released_at.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS wage_request_lines (
  id                  UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  wage_request_id     UUID          NOT NULL REFERENCES wage_requests(id) ON DELETE CASCADE,
  seq                 SMALLINT      NOT NULL,
  worker_id           UUID          NOT NULL REFERENCES workers(id) ON DELETE CASCADE,
  worker_user_id      UUID          REFERENCES users(id) ON DELETE SET NULL,
  worker_name         VARCHAR(100)  NOT NULL,
  days_present        INTEGER       NOT NULL DEFAULT 0,
  days_late           INTEGER       NOT NULL DEFAULT 0,
  days_absent         INTEGER       NOT NULL DEFAULT 0,
  days_leave          INTEGER       NOT NULL DEFAULT 0,
  daily_wage_pkr      DECIMAL(10,2) NOT NULL,
  late_deduction_pct  DECIMAL(5,2)  NOT NULL DEFAULT 0,
  earned_pkr          DECIMAL(12,2) NOT NULL CHECK (earned_pkr >= 0),
  adjustment_pkr      DECIMAL(12,2) NOT NULL DEFAULT 0,
  adjustment_reason   TEXT,
  amount_pkr          DECIMAL(12,2) NOT NULL CHECK (amount_pkr > 0),
  pay_method          VARCHAR(10)   NOT NULL CHECK (pay_method IN ('cropsify','cash')),
  account_flags       TEXT[]        NOT NULL DEFAULT '{}',
  flag_released_at    TIMESTAMPTZ,

  payout_status       VARCHAR(12)   NOT NULL DEFAULT 'waiting'
                      CHECK (payout_status IN ('waiting','queued','on_hold','processing','sent',
                                               'failed','manual','cancelled','cash_due','cash_paid')),
  payout_account_id   UUID          REFERENCES payout_accounts(id) ON DELETE SET NULL,
  payout_provider     VARCHAR(20),
  payout_ref          VARCHAR(80),
  payout_code         VARCHAR(40),
  payout_message      TEXT,
  payout_attempts     INTEGER       NOT NULL DEFAULT 0,
  next_attempt_at     TIMESTAMPTZ,
  sent_at             TIMESTAMPTZ,
  cash_paid_at        TIMESTAMPTZ,

  received_at         TIMESTAMPTZ,
  disputed_at         TIMESTAMPTZ,
  dispute_note        TEXT,

  issue               VARCHAR(20)
                      CHECK (issue IN ('payout_failed','no_account','not_received','account_flagged')),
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
  CHECK (amount_pkr = earned_pkr + adjustment_pkr),
  CHECK (adjustment_pkr = 0 OR char_length(trim(COALESCE(adjustment_reason, ''))) >= 5),
  UNIQUE (wage_request_id, seq),
  UNIQUE (wage_request_id, worker_id)
);

CREATE INDEX IF NOT EXISTS idx_wage_lines_request ON wage_request_lines (wage_request_id, seq);
CREATE INDEX IF NOT EXISTS idx_wage_lines_worker  ON wage_request_lines (worker_id);
CREATE INDEX IF NOT EXISTS idx_wage_lines_worker_user
  ON wage_request_lines (worker_user_id, created_at DESC) WHERE worker_user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_wage_lines_due
  ON wage_request_lines (next_attempt_at) WHERE payout_status IN ('queued','on_hold','processing');
CREATE INDEX IF NOT EXISTS idx_wage_lines_issue
  ON wage_request_lines (issue_opened_at) WHERE issue IS NOT NULL AND issue_resolved_at IS NULL;

-- ---------------------------------------------------------------------------
-- wage_events — the timeline of a request and its lines. Append-only.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS wage_events (
  id               BIGSERIAL     PRIMARY KEY,
  wage_request_id  UUID          NOT NULL REFERENCES wage_requests(id) ON DELETE CASCADE,
  line_id          UUID          REFERENCES wage_request_lines(id) ON DELETE CASCADE,
  actor            VARCHAR(12)   NOT NULL
                   CHECK (actor IN ('system','landowner','manager','worker','admin','safepay','payout')),
  actor_id         UUID          REFERENCES users(id) ON DELETE SET NULL,
  event            VARCHAR(40)   NOT NULL,
  message          TEXT,
  detail           JSONB,
  created_at       TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_wage_events_request ON wage_events (wage_request_id, id);
CREATE INDEX IF NOT EXISTS idx_wage_events_line    ON wage_events (line_id, id) WHERE line_id IS NOT NULL;

COMMIT;
