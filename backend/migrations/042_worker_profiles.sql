-- =============================================================================
-- Migration 042: worker_profiles — what a worker says about themselves
--
--   A worker can sign up on their own, but until now a manager could only take
--   on someone they typed in by hand (FR1.28). This is the worker's side of the
--   same directory landowners use for managers (manager_profiles, migration 013):
--   where they are looking for work, what they can do, and whether they want any.
--
--   Kept apart from `workers` on purpose. A `workers` row is one employment on
--   one parcel, made by a manager; this row is the person, made by themselves,
--   and exists whether or not anyone has hired them.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS worker_profiles (
  user_id          UUID         PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  -- Free text, like manager_profiles.location ("Shujabad, Multan"). A manager's
  -- region is matched against it by place name, not by coordinates: a worker
  -- has no parcel of their own to measure from.
  location         VARCHAR(200),
  skills           TEXT[]       NOT NULL DEFAULT '{}',
  years_experience SMALLINT     CHECK (years_experience >= 0 AND years_experience <= 80),
  -- Off means "do not list me": a worker who has enough work is not offered to
  -- every manager in the district.
  is_available     BOOLEAN      NOT NULL DEFAULT TRUE,
  updated_at       TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_worker_profiles_available
  ON worker_profiles (is_available) WHERE is_available = TRUE;

COMMIT;
