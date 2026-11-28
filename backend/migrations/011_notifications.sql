-- =============================================================================
-- Migration 011: in-app notifications
--
--   One row per thing a user should be told about. Every module routes through
--   notification.service.notify() rather than writing here directly, so delivery
--   rules (channel toggles, quiet hours) live in exactly one place.
--
--   Delivery is in-app only for now. A push adapter goes behind the same notify()
--   call; `delivered_push` records whether that adapter has taken the row, so
--   adding push later does not re-send everything already shown in the app.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS notifications (
  id            UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  -- Free-form rather than a CHECK: new modules add types constantly, and a
  -- migration per notification kind is friction with no safety benefit. The
  -- allowed set is asserted in notification.service.js, where it can be read.
  type          VARCHAR(50)  NOT NULL,
  title         VARCHAR(200) NOT NULL,
  body          TEXT,
  -- What the notification is about, so the client can deep-link. Nullable, and
  -- deliberately NOT a foreign key: the target lives in one of many tables, and a
  -- notification should outlive the row it points at rather than cascade away.
  entity_type   VARCHAR(50),
  entity_id     UUID,
  is_read       BOOLEAN      NOT NULL DEFAULT FALSE,
  read_at       TIMESTAMPTZ,
  -- Set when a push adapter has taken this row. Always false today.
  delivered_push BOOLEAN     NOT NULL DEFAULT FALSE,
  created_at    TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

-- The feed query: one user's notifications, newest first.
CREATE INDEX IF NOT EXISTS idx_notifications_user_created
  ON notifications (user_id, created_at DESC);

-- The unread badge, on every dashboard load. Partial: read rows are dead weight here.
CREATE INDEX IF NOT EXISTS idx_notifications_user_unread
  ON notifications (user_id) WHERE is_read = FALSE;

COMMIT;
