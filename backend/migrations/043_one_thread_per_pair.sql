-- =============================================================================
-- Migration 043: one conversation per pair of people, not per parcel
--
--   Threads were unique per parcel, so a manager running two of a landowner's
--   parcels appeared twice in "New message" and could hold two separate
--   conversations with the same person. openThread now reuses the pair's
--   existing thread whatever parcel it was opened from; this folds the
--   duplicates made before that into one.
--
--   For each pair with more than one thread, the most recently active thread
--   is kept. The others' messages move into it (nothing is deleted but the
--   emptied thread rows), and notifications that pointed at them are re-aimed
--   so tapping an old one still opens the conversation.
--
--   migrate.js replays every file on each run. With no duplicates left there
--   is nothing to fold, so a replay does nothing.
-- =============================================================================

BEGIN;

CREATE TEMP TABLE thread_merge ON COMMIT DROP AS
SELECT id AS old_id,
       first_value(id) OVER (
         PARTITION BY kind, manager_id, COALESCE(landowner_id, worker_user_id)
         ORDER BY last_message_at DESC NULLS LAST, created_at DESC, id
       ) AS keep_id
FROM message_threads;

DELETE FROM thread_merge WHERE old_id = keep_id;

UPDATE messages m SET thread_id = tm.keep_id
FROM thread_merge tm WHERE m.thread_id = tm.old_id;

UPDATE notifications n SET entity_id = tm.keep_id
FROM thread_merge tm WHERE n.entity_type = 'thread' AND n.entity_id = tm.old_id;

DELETE FROM message_threads t USING thread_merge tm WHERE t.id = tm.old_id;

COMMIT;
