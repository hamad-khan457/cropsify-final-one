-- =============================================================================
-- Migration 024: manager ↔ worker conversations, and voice messages
--
--   Threads were landowner ↔ manager only. A thread now has a `kind`:
--     landowner_manager  landowner_id + manager_id   (as before)
--     manager_worker     manager_id + worker_user_id (new)
--   Each conversation stays between the two people in it: a landowner does not
--   read their manager's chats with workers, and a worker never talks to the
--   landowner directly — the chain of responsibility is the product's model.
--
--   Messages gain a `kind`: text (body required, as before) or voice (an audio
--   attachment and its length; body optional). The audio is an `attachments`
--   row of kind `voice_message`, so it gets the same storage, byte-signature
--   check and size limit as every other upload.
--
--   migrate.js replays every file on each run, so this must stay idempotent:
--   ADD COLUMN IF NOT EXISTS, constraints dropped-and-re-added or guarded.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- Threads
-- ---------------------------------------------------------------------------

ALTER TABLE message_threads
  ADD COLUMN IF NOT EXISTS kind VARCHAR(20) NOT NULL DEFAULT 'landowner_manager';
ALTER TABLE message_threads
  ADD COLUMN IF NOT EXISTS worker_user_id UUID REFERENCES users(id) ON DELETE CASCADE;
-- A manager ↔ worker thread has no landowner in it.
ALTER TABLE message_threads ALTER COLUMN landowner_id DROP NOT NULL;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'message_threads_kind_check') THEN
    ALTER TABLE message_threads ADD CONSTRAINT message_threads_kind_check CHECK (
      (kind = 'landowner_manager' AND landowner_id IS NOT NULL AND worker_user_id IS NULL)
      OR (kind = 'manager_worker' AND worker_user_id IS NOT NULL AND landowner_id IS NULL)
    );
  END IF;
END $$;

-- One conversation per manager and worker per parcel — the landowner ↔ manager
-- pair already has its UNIQUE (parcel_id, landowner_id, manager_id).
CREATE UNIQUE INDEX IF NOT EXISTS uq_message_threads_manager_worker
  ON message_threads (parcel_id, manager_id, worker_user_id) WHERE kind = 'manager_worker';

CREATE INDEX IF NOT EXISTS idx_message_threads_worker
  ON message_threads (worker_user_id, last_message_at DESC NULLS LAST);

-- ---------------------------------------------------------------------------
-- Messages
-- ---------------------------------------------------------------------------

ALTER TABLE messages ADD COLUMN IF NOT EXISTS kind VARCHAR(10) NOT NULL DEFAULT 'text';
-- SET NULL, not CASCADE: if the audio file is removed the message stays in the
-- conversation as "voice message unavailable" rather than vanishing.
ALTER TABLE messages
  ADD COLUMN IF NOT EXISTS attachment_id UUID REFERENCES attachments(id) ON DELETE SET NULL;
ALTER TABLE messages ADD COLUMN IF NOT EXISTS duration_ms INTEGER;

-- Text needs words; voice needs a length. The old rule (body non-empty) would
-- reject every voice message.
ALTER TABLE messages DROP CONSTRAINT IF EXISTS messages_body_check;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'messages_content_check') THEN
    ALTER TABLE messages ADD CONSTRAINT messages_content_check CHECK (
      (kind = 'text' AND char_length(trim(body)) > 0)
      OR (kind = 'voice' AND duration_ms > 0)
    );
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- Attachments: allow voice recordings
-- ---------------------------------------------------------------------------

-- Replaced only while it does not yet allow voice. Replaying an unconditional
-- DROP/ADD would narrow the list again after a later migration (030) widened it,
-- and fail on the rows that use the wider list.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'attachments_kind_check'
       AND pg_get_constraintdef(oid) LIKE '%voice_message%'
  ) THEN
    ALTER TABLE attachments DROP CONSTRAINT IF EXISTS attachments_kind_check;
    ALTER TABLE attachments ADD CONSTRAINT attachments_kind_check CHECK (
      kind IN ('task_proof', 'expense_receipt', 'parcel_document', 'profile_photo', 'voice_message')
    );
  END IF;
END $$;

COMMIT;
