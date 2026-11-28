-- =============================================================================
-- Migration 017: landowner ↔ manager messaging, per parcel
--
--   FR: "exchange in-app messages within the context of a specific parcel". The
--   parcel context is the point — a landowner with four parcels and three
--   managers needs to know which field a message is about without being told.
--
--   Two-party threads only, by design. Group chat would need a participants
--   table and read receipts per person; nothing in the SRS asks for it, and the
--   simpler shape makes "have I read this" a single nullable column.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS message_threads (
  id              UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  parcel_id       UUID         NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  landowner_id    UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  manager_id      UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  -- Denormalised so the thread list can sort by recent activity without a
  -- correlated subquery per row. Written by the service on every send.
  last_message_at TIMESTAMPTZ,
  created_at      TIMESTAMPTZ  NOT NULL DEFAULT NOW(),

  -- One conversation per pair per parcel. Makes "open a thread" idempotent:
  -- tapping the manager twice continues the thread rather than forking it.
  UNIQUE (parcel_id, landowner_id, manager_id)
);

CREATE INDEX IF NOT EXISTS idx_message_threads_landowner
  ON message_threads (landowner_id, last_message_at DESC NULLS LAST);
CREATE INDEX IF NOT EXISTS idx_message_threads_manager
  ON message_threads (manager_id, last_message_at DESC NULLS LAST);

CREATE TABLE IF NOT EXISTS messages (
  id         UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  thread_id  UUID         NOT NULL REFERENCES message_threads(id) ON DELETE CASCADE,
  -- Kept when the account goes: a conversation with a blank half is still a
  -- record, and cascading would delete the other party's context too.
  sender_id  UUID         REFERENCES users(id) ON DELETE SET NULL,
  body       TEXT         NOT NULL CHECK (char_length(trim(body)) > 0),
  -- When the *other* party read it. Two-party threads make one column enough.
  read_at    TIMESTAMPTZ,
  created_at TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_messages_thread ON messages (thread_id, created_at DESC);

-- The unread badge: messages in a thread the caller did not send and has not read.
CREATE INDEX IF NOT EXISTS idx_messages_unread
  ON messages (thread_id, sender_id) WHERE read_at IS NULL;

COMMIT;
