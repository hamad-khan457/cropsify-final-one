-- =============================================================================
-- Migration 048: scheduled admin reports (SRS FE-9, FR10.5)
--
--   An admin can download a dataset (users, finance, tasks, KPIs) as CSV or PDF
--   from GET /admin/export, and can schedule the same report to be emailed
--   weekly or monthly. The `send_scheduled_reports` job reads this table and
--   records itself in job_runs like every other job, so the System health strip
--   shows it as stale if it stops running.
--
--   last_sent_at / next_due_at make the job idempotent: it claims a schedule by
--   moving next_due_at forward in the same statement that selects it, so two
--   overlapping runs cannot both mail the same report.
--
--   A schedule is switched off (is_active = FALSE), not deleted, so the audit log
--   entries that mention it keep pointing at something.
--
--   Every download and every schedule change is an admin_audit_log row.
--
--   migrate.js replays every file on each run, so each step checks first.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS report_schedules (
  id           UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  dataset      VARCHAR(10)   NOT NULL CHECK (dataset IN ('users','finance','tasks','kpis')),
  format       VARCHAR(4)    NOT NULL DEFAULT 'csv' CHECK (format IN ('csv','pdf')),
  frequency    VARCHAR(8)    NOT NULL CHECK (frequency IN ('weekly','monthly')),
  recipients   TEXT[]        NOT NULL CHECK (cardinality(recipients) BETWEEN 1 AND 10),
  is_active    BOOLEAN       NOT NULL DEFAULT TRUE,
  next_due_at  TIMESTAMPTZ   NOT NULL,
  last_sent_at TIMESTAMPTZ,
  last_error   TEXT,
  created_by   UUID          REFERENCES users(id) ON DELETE SET NULL,
  created_at   TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  updated_at   TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_report_schedules_due
  ON report_schedules (next_due_at) WHERE is_active;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'admin_audit_log_action_check'
       AND pg_get_constraintdef(oid) LIKE '%export.download%'
  ) THEN
    ALTER TABLE admin_audit_log DROP CONSTRAINT IF EXISTS admin_audit_log_action_check;
    ALTER TABLE admin_audit_log ADD CONSTRAINT admin_audit_log_action_check CHECK (
      action IN ('user.deactivate','user.activate','plan.grant','plan.revoke',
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
