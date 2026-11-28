-- =============================================================================
-- Migration 058: training recommendations on worker ratings (SRS M1 FE-7)
--
--   A manager rating a worker can now say what training would help, as topics
--   from a fixed list (so they can be counted) plus an optional note. The list
--   is checked by the API (worker.validators TRAINING_TOPICS), not here, so a
--   topic can be added without a migration.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

ALTER TABLE worker_ratings ADD COLUMN IF NOT EXISTS training_topics TEXT[] NOT NULL DEFAULT '{}';
ALTER TABLE worker_ratings ADD COLUMN IF NOT EXISTS training_note TEXT;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'worker_ratings_training_note_check') THEN
    ALTER TABLE worker_ratings ADD CONSTRAINT worker_ratings_training_note_check
      CHECK (training_note IS NULL OR char_length(training_note) <= 300);
  END IF;
END $$;

COMMIT;
