-- =============================================================================
-- Migration 019: seasonal plans and their activities
--
--   Closes FR2.12 / ER12, where accepting a crop recommendation recorded the
--   choice and then did nothing. Accepting now lays out the season: sowing,
--   irrigations, fertiliser, scouting and harvest, on real dates.
--
--   The plan is generated from the recommendation's stored snapshot, not from a
--   fresh call to the agro service. That is deliberate: the snapshot is what the
--   landowner actually saw and accepted, so the plan matches the decision rather
--   than whatever the knowledge base says this afternoon.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- seasonal_plans
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS seasonal_plans (
  id                UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  parcel_id         UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  -- The decision this plan came from. Kept so a plan can always be traced back
  -- to the figures that justified it.
  recommendation_id UUID          REFERENCES crop_recommendations(id) ON DELETE SET NULL,

  crop_id           VARCHAR(64)   NOT NULL,
  crop_name         VARCHAR(100)  NOT NULL,
  season            VARCHAR(20),

  sowing_date       DATE          NOT NULL,
  harvest_date      DATE          NOT NULL,
  -- Copied from the parcel at generation time. The parcel could be redrawn later,
  -- and a plan's input quantities belong to the area it was planned for.
  area_acres        DECIMAL(10,3),

  status            VARCHAR(20)   NOT NULL DEFAULT 'active'
                    CHECK (status IN ('active','completed','abandoned')),

  -- The crop snapshot the schedule was built from: stage lengths, water figure,
  -- sowing window. Answers "why is the second irrigation on the 14th" without
  -- re-deriving it from a knowledge base that has since moved on.
  generated_from    JSONB         NOT NULL DEFAULT '{}',
  -- Anything the generator could not do cleanly — a sowing window already past,
  -- a missing stage length. Surfaced to the landowner rather than hidden.
  warnings          JSONB         NOT NULL DEFAULT '[]',

  created_by        UUID          REFERENCES users(id) ON DELETE SET NULL,
  created_at        TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  updated_at        TIMESTAMPTZ   NOT NULL DEFAULT NOW(),

  CHECK (harvest_date > sowing_date)
);

-- A parcel grows one crop at a time. Partial, so finished and abandoned plans
-- stay on the record and a new season can begin.
CREATE UNIQUE INDEX IF NOT EXISTS idx_seasonal_plans_one_active
  ON seasonal_plans (parcel_id) WHERE status = 'active';

-- Accepting the same recommendation twice must find the existing plan, not build
-- a second one.
CREATE UNIQUE INDEX IF NOT EXISTS idx_seasonal_plans_recommendation
  ON seasonal_plans (recommendation_id) WHERE recommendation_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_seasonal_plans_parcel
  ON seasonal_plans (parcel_id, created_at DESC);

-- ---------------------------------------------------------------------------
-- plan_activities
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS plan_activities (
  id                UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  plan_id           UUID          NOT NULL REFERENCES seasonal_plans(id) ON DELETE CASCADE,

  activity_type     VARCHAR(30)   NOT NULL
                    CHECK (activity_type IN ('sowing','irrigation','fertilisation',
                                             'pest_control','weeding','harvest')),
  title             VARCHAR(200)  NOT NULL,
  details           TEXT,
  -- FAO-56 growth stage, which is what the crop's stage_days describes.
  stage             VARCHAR(20)
                    CHECK (stage IS NULL OR stage IN ('initial','development',
                                                      'mid_season','late_season')),

  scheduled_date    DATE          NOT NULL,
  -- Never changes. Keeping the original beside the current date is what makes a
  -- weather reschedule visible as a change rather than as the plan always having
  -- said that (FR8.5 / ER30).
  original_date     DATE          NOT NULL,
  reschedule_reason TEXT,

  status            VARCHAR(20)   NOT NULL DEFAULT 'pending'
                    CHECK (status IN ('pending','task_created','done','skipped')),
  -- Set when the manager turns the suggestion into real work (FR5.5).
  task_id           UUID          REFERENCES tasks(id) ON DELETE SET NULL,
  -- Suppresses repeat nudges from the due-soon job.
  suggested_at      TIMESTAMPTZ,

  sort_order        SMALLINT      NOT NULL DEFAULT 0,
  created_at        TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  updated_at        TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_plan_activities_plan
  ON plan_activities (plan_id, scheduled_date, sort_order);

-- The due-soon job and the calendar view both ask "what is coming up".
CREATE INDEX IF NOT EXISTS idx_plan_activities_upcoming
  ON plan_activities (scheduled_date) WHERE status = 'pending';

COMMIT;
