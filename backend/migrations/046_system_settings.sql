-- =============================================================================
-- Migration 046: system configuration (SRS M10 FE-3)
--
--   system_settings holds the values an admin may change without a deploy:
--   feature flags (SMS alerts, the satellite job, weather polling, the email
--   digest) and a handful of parameters (default budget alert %, overdue
--   escalation hours, auto-checkout hour, the scan low-confidence threshold).
--
--   The defaults live in code (settings.service.js), not in seed rows. A
--   missing row means "use the default", so an empty table, a dropped row or a
--   fresh database never breaks the API — and this migration inserts nothing,
--   which keeps it safe to replay.
--
--   API keys are NOT here. Secrets stay in .env; the panel only reports whether
--   each integration is configured and reachable.
--
--   Every change is kept: system_settings_history is append-only (a trigger
--   refuses UPDATE and DELETE, like admin_audit_log), and the change is also an
--   admin_audit_log row with the reason the admin gave.
--
--   migrate.js replays every file on each run, so each step checks first.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS system_settings (
  key        VARCHAR(60)  PRIMARY KEY,
  value      JSONB        NOT NULL,
  updated_by UUID         REFERENCES users(id) ON DELETE SET NULL,
  updated_at TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS system_settings_history (
  id          BIGSERIAL    PRIMARY KEY,
  key         VARCHAR(60)  NOT NULL,
  -- NULL when the setting was still on its code default.
  old_value   JSONB,
  new_value   JSONB        NOT NULL,
  changed_by  UUID,
  changed_by_email TEXT,
  reason      TEXT         NOT NULL,
  changed_at  TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_system_settings_history_key
  ON system_settings_history (key, changed_at DESC);

CREATE OR REPLACE FUNCTION system_settings_history_immutable() RETURNS trigger AS $$
BEGIN
  RAISE EXCEPTION 'system_settings_history is append-only (% refused)', TG_OP
    USING ERRCODE = 'insufficient_privilege';
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_system_settings_history_immutable ON system_settings_history;
CREATE TRIGGER trg_system_settings_history_immutable
  BEFORE UPDATE OR DELETE ON system_settings_history
  FOR EACH ROW EXECUTE FUNCTION system_settings_history_immutable();

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'admin_audit_log_action_check'
       AND pg_get_constraintdef(oid) LIKE '%setting.update%'
  ) THEN
    ALTER TABLE admin_audit_log DROP CONSTRAINT IF EXISTS admin_audit_log_action_check;
    ALTER TABLE admin_audit_log ADD CONSTRAINT admin_audit_log_action_check CHECK (
      action IN ('user.deactivate','user.activate','plan.grant','plan.revoke',
                 'salary_scale.publish',
                 'moderation.dismiss','moderation.warn','moderation.hide',
                 'moderation.uphold','moderation.overturn',
                 'setting.update')
    );
  END IF;
END $$;

COMMIT;
