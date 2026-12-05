-- =============================================================================
-- Migration 068: the autonomous farm agent (docs/AGENT-PLAN.md, SRS BO-7, BO-10)
--
--   One language-model agent that wakes on triggers (daily review, crop stage,
--   weather alert, heavy rain, satellite stress, overdue task, budget, "run now"),
--   reads a parcel through tools and proposes changes. A policy in code decides
--   each change: done alone, sent to the landowner for approval, or refused.
--
--   agent_runs      one queued or finished run for one parcel, with its triggers
--   agent_run_keys  "this trigger already queued today": a trigger queues once,
--                   even when it was merged into another run of the hour
--   agent_steps     every model round and tool call of a run. Append-only.
--   agent_actions   every write the agent proposed, with the policy's verdict and
--                   what became of it. Only an approval's outcome may be written
--                   later; what was proposed and why never changes.
--
--   Rows go away only with their parcel (ON DELETE CASCADE): the guards below let
--   a cascade through and refuse a direct UPDATE or DELETE (pg_trigger_depth()
--   is 1 for a statement, more inside the foreign key's own trigger).
--
--   migrate.js replays every file on each run, so each step checks first.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS agent_runs (
  id                 UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  parcel_id          UUID         NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  triggers           JSONB        NOT NULL DEFAULT '[]'::jsonb,   -- [{type, reason, values, at}]
  mode               VARCHAR(10)  CHECK (mode IN ('shadow','live')),   -- set when it starts
  simulated          BOOLEAN      NOT NULL DEFAULT false,
  requested_by       UUID         REFERENCES users(id) ON DELETE SET NULL,  -- "run now" / simulate
  status             VARCHAR(10)  NOT NULL DEFAULT 'queued'
                     CHECK (status IN ('queued','running','done','failed','skipped')),
  summary            TEXT,
  error              TEXT,
  rounds             INT          NOT NULL DEFAULT 0,
  model              VARCHAR(120),
  prompt_version     VARCHAR(40),
  prompt_tokens      INT,
  completion_tokens  INT,
  latency_ms         INT,
  created_at         TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
  started_at         TIMESTAMPTZ,
  finished_at        TIMESTAMPTZ
);

-- An event run waits a few minutes so triggers from one job tick (an alert and the
-- rain behind it; several stressed zones) merge into one run. Run now does not wait.
ALTER TABLE agent_runs ADD COLUMN IF NOT EXISTS not_before TIMESTAMPTZ NOT NULL DEFAULT NOW();

-- Times the run was started. A run the model could not answer (rate limit, provider
-- down) before it proposed anything goes back to the queue, a few times, later.
ALTER TABLE agent_runs ADD COLUMN IF NOT EXISTS attempts INT NOT NULL DEFAULT 0;

CREATE INDEX IF NOT EXISTS idx_agent_runs_queue  ON agent_runs (status, created_at);
CREATE INDEX IF NOT EXISTS idx_agent_runs_parcel ON agent_runs (parcel_id, created_at DESC);

CREATE TABLE IF NOT EXISTS agent_run_keys (
  run_key     VARCHAR(160)  PRIMARY KEY,          -- parcel:trigger:PKT date (or a time bucket)
  run_id      UUID          NOT NULL REFERENCES agent_runs(id) ON DELETE CASCADE,
  created_at  TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_agent_run_keys_run ON agent_run_keys (run_id);

CREATE TABLE IF NOT EXISTS agent_steps (
  id          BIGSERIAL     PRIMARY KEY,
  run_id      UUID          NOT NULL REFERENCES agent_runs(id) ON DELETE CASCADE,
  seq         INT           NOT NULL,
  kind        VARCHAR(10)   NOT NULL CHECK (kind IN ('model','tool')),
  tool        VARCHAR(40),
  arguments   JSONB,
  result      JSONB,                              -- shortened by the runner
  ok          BOOLEAN       NOT NULL,
  error       TEXT,
  latency_ms  INT,
  created_at  TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_agent_steps_run ON agent_steps (run_id, seq);

CREATE TABLE IF NOT EXISTS agent_actions (
  id               UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  run_id           UUID          NOT NULL REFERENCES agent_runs(id) ON DELETE CASCADE,
  parcel_id        UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  kind             VARCHAR(20)   NOT NULL
                   CHECK (kind IN ('create_task','update_task','cancel_task','notify')),
  category         VARCHAR(20),                   -- check, scouting, irrigation, spray, fertiliser, labour, other
  task_id          UUID          REFERENCES tasks(id) ON DELETE SET NULL,
  payload          JSONB         NOT NULL,
  reason           TEXT          NOT NULL,
  text_en          TEXT,
  text_ur          TEXT,
  verdict          VARCHAR(10)   NOT NULL CHECK (verdict IN ('auto','approval','refused')),
  why              TEXT,                          -- the policy's explanation
  status           VARCHAR(20)   NOT NULL
                   CHECK (status IN ('done','shadow','awaiting_approval','approved',
                                     'rejected','expired','refused','failed')),
  error            TEXT,
  task_updated_at  TIMESTAMPTZ,                   -- snapshot: an approval is refused if the task changed since
  decided_by       UUID          REFERENCES users(id) ON DELETE SET NULL,
  decided_at       TIMESTAMPTZ,
  expires_at       TIMESTAMPTZ,
  created_at       TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

-- The landowner's note when rejecting (optional); written with the decision.
ALTER TABLE agent_actions ADD COLUMN IF NOT EXISTS decision_note TEXT;

CREATE INDEX IF NOT EXISTS idx_agent_actions_parcel  ON agent_actions (parcel_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_agent_actions_run     ON agent_actions (run_id);
CREATE INDEX IF NOT EXISTS idx_agent_actions_pending ON agent_actions (expires_at)
  WHERE status = 'awaiting_approval';

-- agent_steps: append-only.
CREATE OR REPLACE FUNCTION agent_steps_immutable() RETURNS trigger AS $$
BEGIN
  IF TG_OP = 'DELETE' AND pg_trigger_depth() > 1 THEN
    RETURN OLD;                                   -- the run or its parcel was deleted
  END IF;
  RAISE EXCEPTION 'agent_steps is append-only (% refused)', TG_OP
    USING ERRCODE = 'insufficient_privilege';
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_agent_steps_immutable ON agent_steps;
CREATE TRIGGER trg_agent_steps_immutable
  BEFORE UPDATE OR DELETE ON agent_steps
  FOR EACH ROW EXECUTE FUNCTION agent_steps_immutable();

-- agent_actions: what was proposed and why never changes. An approval request
-- may move once, to its outcome; an approved new task records the task it made.
CREATE OR REPLACE FUNCTION agent_actions_guard() RETURNS trigger AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF pg_trigger_depth() > 1 THEN RETURN OLD; END IF;
    RAISE EXCEPTION 'agent_actions rows are not deleted'
      USING ERRCODE = 'insufficient_privilege';
  END IF;

  IF NEW.run_id IS DISTINCT FROM OLD.run_id OR NEW.parcel_id IS DISTINCT FROM OLD.parcel_id
     OR NEW.kind IS DISTINCT FROM OLD.kind OR NEW.category IS DISTINCT FROM OLD.category
     OR NEW.payload IS DISTINCT FROM OLD.payload OR NEW.reason IS DISTINCT FROM OLD.reason
     OR NEW.text_en IS DISTINCT FROM OLD.text_en OR NEW.text_ur IS DISTINCT FROM OLD.text_ur
     OR NEW.verdict IS DISTINCT FROM OLD.verdict OR NEW.why IS DISTINCT FROM OLD.why
     OR NEW.task_updated_at IS DISTINCT FROM OLD.task_updated_at
     OR NEW.expires_at IS DISTINCT FROM OLD.expires_at OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'agent_actions: what was proposed cannot change'
      USING ERRCODE = 'insufficient_privilege';
  END IF;

  -- The task or the decider was deleted: the foreign key clears the reference.
  IF pg_trigger_depth() > 1
     AND NEW.status IS NOT DISTINCT FROM OLD.status
     AND (NEW.task_id IS NULL OR NEW.task_id IS NOT DISTINCT FROM OLD.task_id)
     AND (NEW.decided_by IS NULL OR NEW.decided_by IS NOT DISTINCT FROM OLD.decided_by) THEN
    RETURN NEW;
  END IF;

  IF OLD.status <> 'awaiting_approval'
     OR NEW.status NOT IN ('approved','rejected','expired','failed') THEN
    RAISE EXCEPTION 'agent_actions: only a pending approval can be decided (% -> %)', OLD.status, NEW.status
      USING ERRCODE = 'insufficient_privilege';
  END IF;
  IF NEW.task_id IS DISTINCT FROM OLD.task_id
     AND NOT (OLD.task_id IS NULL AND OLD.kind = 'create_task' AND NEW.status = 'approved') THEN
    RAISE EXCEPTION 'agent_actions: the task of a proposal cannot change'
      USING ERRCODE = 'insufficient_privilege';
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_agent_actions_guard ON agent_actions;
CREATE TRIGGER trg_agent_actions_guard
  BEFORE UPDATE OR DELETE ON agent_actions
  FOR EACH ROW EXECUTE FUNCTION agent_actions_guard();

-- tasks.source gains 'ai_agent'. Migration 014 declared the CHECK inline, so its
-- name is the generated one: found by its definition, as migration 038 does.
DO $$
DECLARE
  old_check text;
BEGIN
  SELECT conname INTO old_check
  FROM pg_constraint
  WHERE conrelid = 'tasks'::regclass
    AND contype = 'c'
    AND pg_get_constraintdef(oid) LIKE '%''calendar''%'
    AND pg_get_constraintdef(oid) LIKE '%''disease''%'
    AND pg_get_constraintdef(oid) NOT LIKE '%ai_agent%';
  IF old_check IS NOT NULL THEN
    EXECUTE format('ALTER TABLE tasks DROP CONSTRAINT %I', old_check);
    ALTER TABLE tasks ADD CONSTRAINT tasks_source_check
      CHECK (source IN ('landowner','manager','calendar','satellite','weather','disease','ai_agent'));
  END IF;
END $$;

COMMIT;
