-- =============================================================================
-- Migration 014: tasks, subtasks, proof, and the append-only lifecycle log
--
--   The critical path. Every agentic loop in the SRS ends here: a satellite
--   anomaly, a high-severity disease diagnosis, a weather risk and a calendar
--   activity all terminate in "create a task and assign it to the responsible
--   manager" (ER10, ER27, ER33, FR5.5). `source` records which of them did.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- tasks
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS tasks (
  id                UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  parcel_id         UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  -- Kept when the account goes: who asked for the work and who was responsible
  -- for it is the record, and it must survive the pointer.
  created_by        UUID          REFERENCES users(id) ON DELETE SET NULL,
  assigned_to       UUID          REFERENCES users(id) ON DELETE SET NULL,

  title             VARCHAR(200)  NOT NULL,
  instructions      TEXT,
  success_criteria  TEXT,
  priority          VARCHAR(10)   NOT NULL DEFAULT 'medium'
                    CHECK (priority IN ('high','medium','low')),
  status            VARCHAR(20)   NOT NULL DEFAULT 'pending'
                    CHECK (status IN ('pending','in_progress','done','pending_review',
                                      'approved','needs_redo','cancelled')),
  due_at            TIMESTAMPTZ,

  -- Who or what created it. 'landowner'/'manager' are people; the rest are agents,
  -- and the app labels those differently (FR5.15 "Satellite Triggered").
  source            VARCHAR(20)   NOT NULL DEFAULT 'landowner'
                    CHECK (source IN ('landowner','manager','calendar','satellite','weather','disease')),

  -- FR5.3: a blocked task cannot start until its prerequisite is approved.
  blocked_by        UUID          REFERENCES tasks(id) ON DELETE SET NULL,

  -- FR5.6. The job that spawns the next instance reads these.
  recurrence        VARCHAR(20)   NOT NULL DEFAULT 'none'
                    CHECK (recurrence IN ('none','daily','weekly','monthly')),
  recurrence_parent UUID          REFERENCES tasks(id) ON DELETE SET NULL,

  escalated_at      TIMESTAMPTZ,
  submitted_at      TIMESTAMPTZ,
  approved_at       TIMESTAMPTZ,
  rejection_reason  TEXT,

  created_at        TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  updated_at        TIMESTAMPTZ   NOT NULL DEFAULT NOW(),

  -- A task cannot block itself. Cycles longer than one are still possible and are
  -- refused in the service, where the whole chain can be walked.
  CHECK (blocked_by IS NULL OR blocked_by <> id)
);

CREATE INDEX IF NOT EXISTS idx_tasks_parcel   ON tasks (parcel_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_tasks_assignee ON tasks (assigned_to, status);
-- The escalation job's query: live tasks that are past due and not yet flagged.
CREATE INDEX IF NOT EXISTS idx_tasks_overdue
  ON tasks (due_at)
  WHERE escalated_at IS NULL AND status IN ('pending','in_progress','needs_redo');

-- ---------------------------------------------------------------------------
-- subtasks  (FR5.12 — the manager's delegation to workers)
--
--   assigned_worker_id points at a user, not at the `workers` employment record
--   Phase 4 adds: a subtask is assigned to a person who logs in, while `workers`
--   will hold the wage and attendance side of the same person.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS subtasks (
  id                 UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  task_id            UUID         NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  title              VARCHAR(200) NOT NULL,
  details            TEXT,
  assigned_worker_id UUID         REFERENCES users(id) ON DELETE SET NULL,
  is_done            BOOLEAN      NOT NULL DEFAULT FALSE,
  done_at            TIMESTAMPTZ,
  sort_order         SMALLINT     NOT NULL DEFAULT 0,
  created_at         TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_subtasks_task   ON subtasks (task_id, sort_order, created_at);
CREATE INDEX IF NOT EXISTS idx_subtasks_worker ON subtasks (assigned_worker_id) WHERE is_done = FALSE;

-- ---------------------------------------------------------------------------
-- task_attachments  (FR5.14, FR5.20 — photo proof)
--   A join table rather than a column: a task collects several photos over its
--   life, and the attachment itself is owned by the attachments module.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS task_attachments (
  task_id       UUID        NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  attachment_id UUID        NOT NULL REFERENCES attachments(id) ON DELETE CASCADE,
  added_by      UUID        REFERENCES users(id) ON DELETE SET NULL,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (task_id, attachment_id)
);

-- ---------------------------------------------------------------------------
-- task_events  (FR5.10 — "complete immutable lifecycle history")
--
--   APPEND ONLY. There is no update or delete path to this table anywhere in the
--   codebase and there must never be one: it is the evidence that a task was
--   actually done, which is the whole trust argument the product rests on.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS task_events (
  id          UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  task_id     UUID         NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  actor_id    UUID         REFERENCES users(id) ON DELETE SET NULL,
  action      VARCHAR(30)  NOT NULL,
  from_status VARCHAR(20),
  to_status   VARCHAR(20),
  note        TEXT,
  created_at  TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_task_events_task ON task_events (task_id, created_at);

-- ---------------------------------------------------------------------------
-- task_templates  (FR5.6 — reusable across parcels)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS task_templates (
  id               UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id         UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  title            VARCHAR(200) NOT NULL,
  instructions     TEXT,
  success_criteria TEXT,
  priority         VARCHAR(10)  NOT NULL DEFAULT 'medium'
                   CHECK (priority IN ('high','medium','low')),
  created_at       TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_task_templates_owner ON task_templates (owner_id, created_at DESC);

-- ---------------------------------------------------------------------------
-- job_runs  (deferred from Phase 0.3 until there was a job to run)
--   Escalation and recurrence are the first two. Recording every run makes a
--   missed one visible instead of silent.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS job_runs (
  id          UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  job_name    VARCHAR(60)  NOT NULL,
  started_at  TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
  finished_at TIMESTAMPTZ,
  status      VARCHAR(20)  NOT NULL DEFAULT 'running'
              CHECK (status IN ('running','ok','failed')),
  detail      JSONB
);

CREATE INDEX IF NOT EXISTS idx_job_runs_name ON job_runs (job_name, started_at DESC);

COMMIT;
