-- =============================================================================
-- Migration 056: the worker's side of finishing a job (FR5.18, FR5.20, FR5.21)
--
--   A worker's job (a subtask) is now completed the way the SRS describes:
--     steps_done           how many of the job's steps the worker has ticked, in
--                          order. The steps are derived by the server from the
--                          job's instruction, so the count cannot be inflated by
--                          the phone, and step n is refused until n-1 is done.
--     proof_attachment_id  the GPS-tagged photo the worker took on the final
--                          step. SET NULL so a removed file leaves the job
--                          (and its task_events trail) standing.
--     proof_within_parcel  where that photo was taken: inside the parcel (TRUE),
--                          outside it (FALSE), or not checkable (NULL — no
--                          boundary). Three-state like attendance's geofence,
--                          because "could not check" is not "outside".
--   The worker's "done" is refused until every step is ticked and the photo is
--   attached. The photo is also linked to the task (task_attachments), so the
--   landowner and manager see it with the rest of the task's proof.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

ALTER TABLE subtasks ADD COLUMN IF NOT EXISTS steps_done SMALLINT NOT NULL DEFAULT 0;
ALTER TABLE subtasks
  ADD COLUMN IF NOT EXISTS proof_attachment_id UUID REFERENCES attachments(id) ON DELETE SET NULL;
ALTER TABLE subtasks ADD COLUMN IF NOT EXISTS proof_within_parcel BOOLEAN;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'subtasks_steps_done_check') THEN
    ALTER TABLE subtasks ADD CONSTRAINT subtasks_steps_done_check CHECK (steps_done >= 0);
  END IF;
END $$;

COMMIT;
