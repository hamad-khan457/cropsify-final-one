-- =============================================================================
-- Migration 067: the admin emails someone about a payout issue
--
--   On a payout that cannot finish by itself (no payout account, a failed
--   payout, "not received"), support can email the manager or the landowner
--   from the admin panel. Each email is a `payout.email` entry in the audit log.
--
--   Earlier migrations each rebuild this constraint only while their own action
--   is missing, so this list (a superset) survives every replay.
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'admin_audit_log_action_check'
       AND pg_get_constraintdef(oid) LIKE '%payout.email%'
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
                 'payout.retry','payout.manual','payout.resolve','payout.email')
    );
  END IF;
END $$;

COMMIT;
