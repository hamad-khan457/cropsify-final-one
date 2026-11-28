-- =============================================================================
-- Migration 039: admin audit log (NFR-S5)
--
--   Every administrator action that changes someone else's account or the
--   platform's money rules is written here: suspending or reactivating a user,
--   granting or removing Pro, publishing a manager salary scale. Knowledge-base
--   edits keep their own trail in agro_kb.kb_audit.
--
--   Tamper-proof at the database, not just the API: a trigger refuses UPDATE
--   and DELETE, so even a direct SQL session cannot rewrite history.
--
--   No foreign key to users on purpose. Removing an account must neither delete
--   its trail nor be blocked by it, so the admin's email is snapshotted too.
--
--   migrate.js replays every file on each run, so each step checks first.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS admin_audit_log (
  id           BIGSERIAL     PRIMARY KEY,
  admin_id     UUID          NOT NULL,
  admin_email  TEXT,
  action       VARCHAR(40)   NOT NULL
               CHECK (action IN ('user.deactivate','user.activate',
                                 'plan.grant','plan.revoke',
                                 'salary_scale.publish')),
  target_type  VARCHAR(30)   NOT NULL,
  target_id    UUID,
  reason       TEXT,
  detail       JSONB,
  created_at   TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_admin_audit_target  ON admin_audit_log (target_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_admin_audit_created ON admin_audit_log (created_at DESC);

CREATE OR REPLACE FUNCTION admin_audit_immutable() RETURNS trigger AS $$
BEGIN
  RAISE EXCEPTION 'admin_audit_log is append-only (% refused)', TG_OP
    USING ERRCODE = 'insufficient_privilege';
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_admin_audit_immutable ON admin_audit_log;
CREATE TRIGGER trg_admin_audit_immutable
  BEFORE UPDATE OR DELETE ON admin_audit_log
  FOR EACH ROW EXECUTE FUNCTION admin_audit_immutable();

COMMIT;
