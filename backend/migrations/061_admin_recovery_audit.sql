-- =============================================================================
-- Migration 061: account recovery from the admin panel (SRS M10 FE-1)
--
--   An admin can send a user a password-reset link or a reset code. That is a
--   change to someone's account made by staff, so it is an audit-log action like
--   suspending one: 'user.recovery' joins the actions the log accepts. Bulk
--   suspend / reactivate writes the existing user.deactivate / user.activate rows,
--   one per account.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'admin_audit_log_action_check'
       AND pg_get_constraintdef(oid) LIKE '%user.recovery%'
  ) THEN
    ALTER TABLE admin_audit_log DROP CONSTRAINT IF EXISTS admin_audit_log_action_check;
    ALTER TABLE admin_audit_log ADD CONSTRAINT admin_audit_log_action_check CHECK (
      action IN ('user.deactivate','user.activate','user.recovery','plan.grant','plan.revoke',
                 'salary_scale.publish',
                 'moderation.dismiss','moderation.warn','moderation.hide',
                 'moderation.uphold','moderation.overturn',
                 'setting.update',
                 'announcement.publish','announcement.end',
                 'export.download','report_schedule.create','report_schedule.disable')
    );
  END IF;
END $$;

COMMIT;
