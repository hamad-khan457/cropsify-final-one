-- =============================================================================
-- Migration 013: managers — profiles, parcel assignment, invitations, ratings
--
--   A task needs an assignee and a permission level, so this lands before tasks.
--   parcel_managers is the authorisation table the rest of the landowner side
--   reads: parcel.access.js answers "may this user touch this parcel" from
--   parcels.owner_id plus a row here, and every later module asks it rather than
--   writing its own check.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- manager_profiles
--   Only managers have a service area and crop expertise, so these live apart
--   from `users` rather than as columns that are null for every other role.
--   Landowners search this to find someone to hire (FR4.1, FR4.2).
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS manager_profiles (
  user_id          UUID         PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  location         VARCHAR(200),
  years_experience SMALLINT     CHECK (years_experience >= 0 AND years_experience <= 80),
  -- Crop names the manager works with. An array rather than a join table: it is
  -- a short list, only ever read whole, and never joined against.
  specializations  TEXT[]       NOT NULL DEFAULT '{}',
  bio              TEXT,
  is_available     BOOLEAN      NOT NULL DEFAULT TRUE,
  updated_at       TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_manager_profiles_available
  ON manager_profiles (is_available) WHERE is_available = TRUE;

-- ---------------------------------------------------------------------------
-- parcel_managers
--   One landowner's parcel, one manager, one set of limits (FR4.2, FR4.3).
--   Revocation is a soft close so the history of who was responsible when a task
--   was completed or an expense approved survives.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS parcel_managers (
  id                 UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  parcel_id          UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  manager_id         UUID          NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  -- Kept when the landowner's account goes: the record of who granted access
  -- matters more than the pointer.
  assigned_by        UUID          REFERENCES users(id) ON DELETE SET NULL,
  permission_level   VARCHAR(20)   NOT NULL DEFAULT 'standard'
                     CHECK (permission_level IN ('view_only','standard','full')),
  -- NULL means no ceiling. Enforced at expense submission in Phase 3.
  max_expense_amount DECIMAL(12,2) CHECK (max_expense_amount IS NULL OR max_expense_amount >= 0),
  can_create_tasks   BOOLEAN       NOT NULL DEFAULT TRUE,
  is_active          BOOLEAN       NOT NULL DEFAULT TRUE,
  assigned_at        TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  revoked_at         TIMESTAMPTZ
);

-- A manager may hold only one live assignment per parcel, but may be re-assigned
-- after a revocation — hence a partial unique index rather than a plain one.
CREATE UNIQUE INDEX IF NOT EXISTS idx_parcel_managers_active_pair
  ON parcel_managers (parcel_id, manager_id) WHERE is_active;

-- "which parcels may this manager see" — the access check, on every request.
CREATE INDEX IF NOT EXISTS idx_parcel_managers_manager
  ON parcel_managers (manager_id) WHERE is_active;

CREATE INDEX IF NOT EXISTS idx_parcel_managers_parcel
  ON parcel_managers (parcel_id) WHERE is_active;

-- ---------------------------------------------------------------------------
-- manager_invitations
--   Inviting someone who is not on the platform yet (FR4.4). The permission
--   settings are decided at invite time and applied when the invite is accepted,
--   so the landowner does not have to come back and configure it afterwards.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS manager_invitations (
  id                 UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  landowner_id       UUID          NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  parcel_id          UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  email              VARCHAR(255),
  phone              VARCHAR(20),
  -- SHA-256 of the token, never the token itself — the same rule refresh_tokens
  -- follows. A database leak must not hand anyone a working invite link.
  token_hash         TEXT          NOT NULL UNIQUE,
  permission_level   VARCHAR(20)   NOT NULL DEFAULT 'standard'
                     CHECK (permission_level IN ('view_only','standard','full')),
  max_expense_amount DECIMAL(12,2),
  can_create_tasks   BOOLEAN       NOT NULL DEFAULT TRUE,
  expires_at         TIMESTAMPTZ   NOT NULL,
  accepted_at        TIMESTAMPTZ,
  accepted_by        UUID          REFERENCES users(id) ON DELETE SET NULL,
  revoked_at         TIMESTAMPTZ,
  created_at         TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  CHECK (email IS NOT NULL OR phone IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS idx_manager_invitations_landowner
  ON manager_invitations (landowner_id, created_at DESC);

-- Accepting during registration looks the invite up by the email it was sent to.
CREATE INDEX IF NOT EXISTS idx_manager_invitations_email
  ON manager_invitations (lower(email)) WHERE accepted_at IS NULL AND revoked_at IS NULL;

-- ---------------------------------------------------------------------------
-- manager_ratings
--   The landowner's monthly 1-5 star judgement (FR4.7), which contributes a
--   fixed share of the performance score. One per manager, per parcel, per month:
--   re-rating the same month updates rather than stacking.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS manager_ratings (
  id           UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  manager_id   UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  landowner_id UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  parcel_id    UUID         NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  -- Always the first of the month; the service normalises before writing.
  month        DATE         NOT NULL,
  stars        SMALLINT     NOT NULL CHECK (stars BETWEEN 1 AND 5),
  note         TEXT,
  created_at   TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
  updated_at   TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
  UNIQUE (manager_id, landowner_id, parcel_id, month)
);

CREATE INDEX IF NOT EXISTS idx_manager_ratings_manager
  ON manager_ratings (manager_id, month DESC);

COMMIT;
