-- =============================================================================
-- Migration 057: the AI assistant's conversations (SRS M9 FE-1, FE-3, FE-4, FE-5)
--
--   assistant_sessions   one conversation. parcel_id / crop_id are what it is about,
--                        so a follow-up ("and how much water?") keeps its subject.
--                        state holds a guided diagnosis in progress (FE-5): which
--                        tree, which questions answered. Never trusted from the
--                        client - the server writes it.
--   assistant_messages   one turn. An assistant turn keeps how it was produced:
--                        intent and language (the agro service's classifier), the
--                        passages it cited and the warnings it carried, the model,
--                        tokens and latency. citations are snapshots (title, page,
--                        passage id), so a rebuilt knowledge base cannot change what
--                        an old answer claimed to rest on.
--
--   Separate from the person-to-person messages module (conversations/messages).
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS assistant_sessions (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id         UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  title           TEXT,
  parcel_id       UUID REFERENCES parcels(id) ON DELETE SET NULL,
  crop_id         TEXT,
  state           JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  last_message_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  archived_at     TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_assistant_sessions_user
  ON assistant_sessions (user_id, last_message_at DESC) WHERE archived_at IS NULL;

CREATE TABLE IF NOT EXISTS assistant_messages (
  id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  session_id         UUID NOT NULL REFERENCES assistant_sessions(id) ON DELETE CASCADE,
  role               TEXT NOT NULL,
  content            TEXT NOT NULL,
  lang               TEXT,
  intent             TEXT,
  intent_confidence  REAL,
  route              TEXT,
  citations          JSONB NOT NULL DEFAULT '[]'::jsonb,
  warnings           JSONB NOT NULL DEFAULT '[]'::jsonb,
  scan_id            UUID REFERENCES scans(id) ON DELETE SET NULL,
  model              TEXT,
  prompt_tokens      INTEGER,
  completion_tokens  INTEGER,
  latency_ms         INTEGER,
  status             TEXT NOT NULL DEFAULT 'complete',
  created_at         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_assistant_messages_session
  ON assistant_messages (session_id, created_at);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'assistant_messages_role_check') THEN
    ALTER TABLE assistant_messages ADD CONSTRAINT assistant_messages_role_check
      CHECK (role IN ('user', 'assistant'));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'assistant_messages_lang_check') THEN
    ALTER TABLE assistant_messages ADD CONSTRAINT assistant_messages_lang_check
      CHECK (lang IS NULL OR lang IN ('ur', 'roman_ur', 'en'));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'assistant_messages_status_check') THEN
    ALTER TABLE assistant_messages ADD CONSTRAINT assistant_messages_status_check
      CHECK (status IN ('complete', 'failed'));
  END IF;
END $$;

COMMIT;
