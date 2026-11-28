-- =============================================================================
-- Migration 021: the morning briefing (FR1.18, ER32)
--
--   At 07:00 the system reads satellite health, today's weather, open tasks and
--   budget status, and pushes a personalised summary without being asked. The
--   composed payload is stored rather than regenerated on request for two
--   reasons: the briefing is a statement about a moment ("this is what your farm
--   looked like on Tuesday morning"), and regenerating it at noon from live data
--   would quietly rewrite what the landowner was told at seven.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS daily_briefings (
  id            UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  briefing_date DATE         NOT NULL,

  -- The whole briefing as it was composed: headline, the lines, and the figures
  -- behind each one. JSONB because its shape follows what the farm had that
  -- morning, and a column per possible line would be a migration per feature.
  payload       JSONB        NOT NULL,

  created_at    TIMESTAMPTZ  NOT NULL DEFAULT NOW(),

  -- One per person per day. Makes the 07:00 job idempotent: a retry after a
  -- partial run must not send a second briefing.
  UNIQUE (user_id, briefing_date)
);

CREATE INDEX IF NOT EXISTS idx_daily_briefings_user
  ON daily_briefings (user_id, briefing_date DESC);

COMMIT;
