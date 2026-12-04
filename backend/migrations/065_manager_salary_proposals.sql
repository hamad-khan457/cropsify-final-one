-- =============================================================================
-- Migration 065: a landowner's salary change is a proposal the manager answers
--
--   Until now "Change salary" wrote a new rate straight away. A salary is an
--   agreement between two people, so a change now waits for the manager: the
--   landowner proposes, the manager accepts (a rate row is written, from the day
--   they accept) or declines, and the landowner may withdraw it while it is
--   pending. At most one proposal per assignment is pending at a time; a new one
--   replaces the old (status 'withdrawn').
--
--   Not covered: the first salary agreed at assignment or in an invitation (the
--   manager agrees by accepting the parcel), and the admin's scale moving every
--   scale-following salary (a published policy, not one landowner's change).
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS manager_salary_proposals (
  id                 UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id      UUID          NOT NULL REFERENCES parcel_managers(id) ON DELETE CASCADE,
  monthly_salary_pkr DECIMAL(12,2) NOT NULL CHECK (monthly_salary_pkr >= 0),
  -- What the rate row will say once accepted: 'landowner' (set by hand) or
  -- 'scale' (back onto the admin's scale, with the band it was taken from).
  basis              VARCHAR(20)   NOT NULL CHECK (basis IN ('scale','landowner')),
  area_acres         DECIMAL(12,3),
  scale_id           UUID          REFERENCES manager_salary_scales(id) ON DELETE SET NULL,
  reason             TEXT,
  status             VARCHAR(20)   NOT NULL DEFAULT 'pending'
                                   CHECK (status IN ('pending','accepted','declined','withdrawn')),
  proposed_by        UUID          REFERENCES users(id) ON DELETE SET NULL,
  created_at         TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  responded_at       TIMESTAMPTZ,
  response_note      TEXT,
  rate_id            UUID          REFERENCES manager_salary_rates(id) ON DELETE SET NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_manager_salary_proposals_pending
  ON manager_salary_proposals (assignment_id) WHERE status = 'pending';

CREATE INDEX IF NOT EXISTS idx_manager_salary_proposals_assignment
  ON manager_salary_proposals (assignment_id, created_at DESC);

COMMIT;
