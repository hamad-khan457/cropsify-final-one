-- =============================================================================
-- Migration 059: comments on a task (SRS M5 FE-3)
--
--   task_comments is the conversation about one task between the landowner and
--   the manager ("live progress per task with a comment section for updates").
--   It is not the task's history: task_events stays the immutable evidence
--   trail, while a comment is something people say, so it can be moderated -
--   hidden_at, and a task_comment kind in content_reports - like a message.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS task_comments (
  id          UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  task_id     UUID         NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  author_id   UUID         REFERENCES users(id) ON DELETE SET NULL,
  body        TEXT         NOT NULL,
  created_at  TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
  hidden_at   TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_task_comments_task ON task_comments (task_id, created_at);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'task_comments_body_check') THEN
    ALTER TABLE task_comments ADD CONSTRAINT task_comments_body_check
      CHECK (char_length(trim(body)) BETWEEN 1 AND 1000);
  END IF;

  -- Moderation may now hold a task comment (widened only if not done yet).
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'content_reports_entity_type_check'
       AND pg_get_constraintdef(oid) LIKE '%task_comment%'
  ) THEN
    ALTER TABLE content_reports DROP CONSTRAINT IF EXISTS content_reports_entity_type_check;
    ALTER TABLE content_reports ADD CONSTRAINT content_reports_entity_type_check
      CHECK (entity_type IN ('message','profile_photo','worker_rating','manager_rating',
                             'support_message','task_comment'));
  END IF;
END $$;

COMMIT;
