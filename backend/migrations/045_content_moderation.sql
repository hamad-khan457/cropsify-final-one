-- =============================================================================
-- Migration 045: content moderation (SRS M10 FE-2)
--
--   content_reports is the moderation queue. A row is raised either by a user
--   (the "Report" action in the app) or by the word list when a message or a
--   rating comment is written — reporter_id is NULL and source = 'word_list'
--   for the second kind, so the panel can say plainly what flagged it.
--
--   What can be moderated is closed by the CHECK on entity_type: message text
--   and voice, profile photos, worker and manager rating comments, and support
--   messages. Task proof, expense receipts, task_events and the risk log are
--   evidence (GOAL: "Evidence is immutable") and are deliberately absent: they
--   get no hidden_at column, and attachments may only be hidden when they are a
--   profile photo, so even a direct SQL session cannot hide a receipt.
--
--   Hiding sets hidden_at on the content. Nothing is deleted, so an overturned
--   appeal restores the content exactly as it was.
--
--   A report moves open → dismissed | actioned; an actioned report may be
--   appealed once by the content's author (→ appealed), and the appeal is
--   decided upheld | overturned. One live report per piece of content: a second
--   user reporting the same message joins the existing report.
--
--   Every admin decision is also written to admin_audit_log, so the audit
--   action list is widened here.
--
--   migrate.js replays every file on each run, so each step checks first.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS content_reports (
  id               UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  entity_type      VARCHAR(20)   NOT NULL
                   CHECK (entity_type IN ('message','profile_photo','worker_rating',
                                          'manager_rating','support_message')),
  entity_id        UUID          NOT NULL,
  -- Whose content it is: the person warned, and the only one who may appeal.
  -- Derived by the server from the content row, never from the request.
  content_owner_id UUID          REFERENCES users(id) ON DELETE CASCADE,
  reporter_id      UUID          REFERENCES users(id) ON DELETE SET NULL,
  source           VARCHAR(10)   NOT NULL CHECK (source IN ('user','word_list')),
  reason           TEXT          NOT NULL CHECK (char_length(trim(reason)) > 0),
  matched_terms    TEXT[],
  -- How many people reported it while it was open; the queue sorts on this.
  report_count     INTEGER       NOT NULL DEFAULT 1,
  status           VARCHAR(12)   NOT NULL DEFAULT 'open'
                   CHECK (status IN ('open','dismissed','actioned','appealed','upheld','overturned')),
  action           VARCHAR(10)   CHECK (action IN ('dismiss','warn','hide')),
  resolution_note  TEXT,
  resolved_by      UUID          REFERENCES users(id) ON DELETE SET NULL,
  resolved_at      TIMESTAMPTZ,
  appeal_text      TEXT,
  appealed_at      TIMESTAMPTZ,
  appeal_note      TEXT,
  appeal_resolved_by UUID        REFERENCES users(id) ON DELETE SET NULL,
  appeal_resolved_at TIMESTAMPTZ,
  created_at       TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  updated_at       TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

-- One live report per piece of content.
CREATE UNIQUE INDEX IF NOT EXISTS uq_content_reports_live
  ON content_reports (entity_type, entity_id) WHERE status IN ('open','appealed');
CREATE INDEX IF NOT EXISTS idx_content_reports_queue
  ON content_reports (status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_content_reports_owner
  ON content_reports (content_owner_id, created_at DESC);

-- Who reported what, so the same person reporting twice does not count twice.
CREATE TABLE IF NOT EXISTS content_report_reporters (
  report_id   UUID         NOT NULL REFERENCES content_reports(id) ON DELETE CASCADE,
  reporter_id UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  reason      TEXT,
  created_at  TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
  PRIMARY KEY (report_id, reporter_id)
);

-- ---------------------------------------------------------------------------
-- hidden_at on the content that may be hidden — and only that content
-- ---------------------------------------------------------------------------

ALTER TABLE messages         ADD COLUMN IF NOT EXISTS hidden_at TIMESTAMPTZ;
ALTER TABLE worker_ratings   ADD COLUMN IF NOT EXISTS hidden_at TIMESTAMPTZ;
ALTER TABLE manager_ratings  ADD COLUMN IF NOT EXISTS hidden_at TIMESTAMPTZ;
ALTER TABLE support_messages ADD COLUMN IF NOT EXISTS hidden_at TIMESTAMPTZ;
ALTER TABLE attachments      ADD COLUMN IF NOT EXISTS hidden_at TIMESTAMPTZ;

-- The database's own guarantee that moderation cannot reach evidence: of all
-- the attachment kinds, only a profile photo can carry hidden_at. A voice
-- message is hidden through its messages row, never through its file.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'attachments_hidden_kind_check') THEN
    ALTER TABLE attachments ADD CONSTRAINT attachments_hidden_kind_check
      CHECK (hidden_at IS NULL OR kind = 'profile_photo');
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- Audit actions: moderation decisions
-- ---------------------------------------------------------------------------

-- Replaced only while it does not yet allow these actions — replaying an
-- unconditional DROP/ADD would narrow the list again after 046–048 widened it.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'admin_audit_log_action_check'
       AND pg_get_constraintdef(oid) LIKE '%moderation.hide%'
  ) THEN
    ALTER TABLE admin_audit_log DROP CONSTRAINT IF EXISTS admin_audit_log_action_check;
    ALTER TABLE admin_audit_log ADD CONSTRAINT admin_audit_log_action_check CHECK (
      action IN ('user.deactivate','user.activate','plan.grant','plan.revoke',
                 'salary_scale.publish',
                 'moderation.dismiss','moderation.warn','moderation.hide',
                 'moderation.uphold','moderation.overturn')
    );
  END IF;
END $$;

COMMIT;
