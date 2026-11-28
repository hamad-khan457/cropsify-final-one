-- =============================================================================
-- Migration 047: announcements (SRS FR10.14)
--
--   An admin publishes a notice to one or more roles for a window of time. It
--   reaches people two ways: a push/in-app notification through notify() when
--   it starts, and a banner in the app from GET /announcements/active until it
--   ends or the user dismisses it.
--
--   body_ur is what a worker sees (workers read Urdu — FR1.34); when it is
--   empty they get the English body rather than nothing.
--
--   pushed_at records that the start-of-window notification went out, so an
--   announcement scheduled for later is pushed once by the job when its window
--   opens, and never twice.
--
--   An announcement is never deleted: ending one early sets ends_at, so the list
--   remains a record of what the platform told its users and when.
--
--   migrate.js replays every file on each run, so each step checks first.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS announcements (
  id           UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  title        VARCHAR(140)  NOT NULL CHECK (char_length(trim(title)) > 0),
  body         TEXT          NOT NULL CHECK (char_length(trim(body)) > 0),
  body_ur      TEXT,
  target_roles TEXT[]        NOT NULL
               CHECK (cardinality(target_roles) > 0
                      AND target_roles <@ ARRAY['landowner','manager','worker']::text[]),
  starts_at    TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  ends_at      TIMESTAMPTZ,
  pushed_at    TIMESTAMPTZ,
  created_by   UUID          REFERENCES users(id) ON DELETE SET NULL,
  created_at   TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  CHECK (ends_at IS NULL OR ends_at > starts_at)
);

CREATE INDEX IF NOT EXISTS idx_announcements_window ON announcements (starts_at, ends_at);
-- The job's working set: windows that have opened but were not pushed yet.
CREATE INDEX IF NOT EXISTS idx_announcements_unpushed
  ON announcements (starts_at) WHERE pushed_at IS NULL;

CREATE TABLE IF NOT EXISTS announcement_dismissals (
  announcement_id UUID         NOT NULL REFERENCES announcements(id) ON DELETE CASCADE,
  user_id         UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  dismissed_at    TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
  PRIMARY KEY (announcement_id, user_id)
);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'admin_audit_log_action_check'
       AND pg_get_constraintdef(oid) LIKE '%announcement.publish%'
  ) THEN
    ALTER TABLE admin_audit_log DROP CONSTRAINT IF EXISTS admin_audit_log_action_check;
    ALTER TABLE admin_audit_log ADD CONSTRAINT admin_audit_log_action_check CHECK (
      action IN ('user.deactivate','user.activate','plan.grant','plan.revoke',
                 'salary_scale.publish',
                 'moderation.dismiss','moderation.warn','moderation.hide',
                 'moderation.uphold','moderation.overturn',
                 'setting.update',
                 'announcement.publish','announcement.end')
    );
  END IF;
END $$;

COMMIT;
