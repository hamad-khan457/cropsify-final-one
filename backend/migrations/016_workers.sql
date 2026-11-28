-- =============================================================================
-- Migration 016: workers, GPS attendance and wages
--
--   The first real proof-of-work loop: a worker's presence is a GPS fix inside
--   the parcel polygon, not a manager's word for it. This is the payoff from
--   migration 010 — `parcels.boundary` is what ST_DWithin measures against.
--
--   No `wage_pkr` column on attendance. Wages are computed from the day's status
--   and the worker's rate whenever they are asked for (FR1.42). Storing the
--   figure would let a corrected attendance record and the pay it implies drift
--   apart, and a wage that disagrees with the attendance behind it is exactly the
--   dispute this module exists to prevent.
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- workers  (FR1.28 — the manager registers them)
--
--   The employment record, separate from the login. `user_id` is nullable: a
--   worker is registered with a name, a phone and a wage before they have ever
--   opened the app, and gets linked to an account if and when they sign up.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS workers (
  id                 UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  parcel_id          UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  registered_by      UUID          REFERENCES users(id) ON DELETE SET NULL,
  user_id            UUID          REFERENCES users(id) ON DELETE SET NULL,

  full_name          VARCHAR(100)  NOT NULL,
  phone              VARCHAR(20),
  skill              VARCHAR(60),
  daily_wage_pkr     DECIMAL(10,2) NOT NULL CHECK (daily_wage_pkr > 0),

  -- FR1.42 calls the late deduction configurable. Held per worker rather than
  -- per landowner: that is the finer grain, so it can express both.
  late_deduction_pct SMALLINT      NOT NULL DEFAULT 25
                     CHECK (late_deduction_pct BETWEEN 0 AND 100),
  -- What counts as late. The mockup shows "In: 8:45 AM · 18 min late", so the
  -- shift start has to be a stored fact rather than a hardcoded 8am.
  shift_start        TIME          NOT NULL DEFAULT '08:00',

  is_active          BOOLEAN       NOT NULL DEFAULT TRUE,
  created_at         TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  updated_at         TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_workers_parcel ON workers (parcel_id) WHERE is_active;

-- One live worker record per person per parcel; re-hiring after a deactivation
-- is still allowed, hence the partial index.
CREATE UNIQUE INDEX IF NOT EXISTS idx_workers_active_user
  ON workers (parcel_id, user_id) WHERE is_active AND user_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- attendance  (FR1.29, FR1.38, ER19-ER21)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS attendance (
  id                 UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  worker_id          UUID          NOT NULL REFERENCES workers(id) ON DELETE CASCADE,
  parcel_id          UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  work_date          DATE          NOT NULL,

  -- FR1.39 / ER19: stamped by the server on receipt. A device clock is settable
  -- by hand, so it is never the record of when someone arrived.
  check_in_at        TIMESTAMPTZ,
  check_out_at       TIMESTAMPTZ,

  status             VARCHAR(20)   NOT NULL DEFAULT 'present'
                     CHECK (status IN ('present','absent','late','leave')),

  -- Where the device said it was. Kept alongside the verdict, not instead of it.
  check_in_lat       DECIMAL(9,6),
  check_in_lng       DECIMAL(9,6),
  check_in_point     geometry(Point, 4326),

  -- TRUE inside the fence, FALSE outside, NULL when the parcel has no boundary
  -- drawn. Three states on purpose: "we checked and it failed" and "we could not
  -- check" are different facts, and collapsing them into FALSE would accuse a
  -- worker of something the data does not show.
  is_within_geofence BOOLEAN,
  distance_m         NUMERIC(10,1),

  -- ER21: the end-of-day job closed this out because nobody checked out.
  auto_checkout      BOOLEAN       NOT NULL DEFAULT FALSE,

  -- FR1.30: every manual change is attributable, with a reason.
  override_by        UUID          REFERENCES users(id) ON DELETE SET NULL,
  override_reason    TEXT,
  override_at        TIMESTAMPTZ,

  created_at         TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  updated_at         TIMESTAMPTZ   NOT NULL DEFAULT NOW(),

  -- One row per worker per day. Makes a double check-in an upsert rather than a
  -- second day's pay.
  UNIQUE (worker_id, work_date)
);

CREATE INDEX IF NOT EXISTS idx_attendance_parcel_date ON attendance (parcel_id, work_date DESC);
CREATE INDEX IF NOT EXISTS idx_attendance_worker_date ON attendance (worker_id, work_date DESC);

-- The auto-checkout job's working set: today's open check-ins.
CREATE INDEX IF NOT EXISTS idx_attendance_open
  ON attendance (work_date) WHERE check_out_at IS NULL AND check_in_at IS NOT NULL;

-- ---------------------------------------------------------------------------
-- worker_ratings  (FR1.33 — feedback of at least 10 characters)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS worker_ratings (
  id         UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
  worker_id  UUID         NOT NULL REFERENCES workers(id) ON DELETE CASCADE,
  manager_id UUID         REFERENCES users(id) ON DELETE SET NULL,
  stars      SMALLINT     NOT NULL CHECK (stars BETWEEN 1 AND 5),
  feedback   TEXT         NOT NULL CHECK (char_length(trim(feedback)) >= 10),
  created_at TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_worker_ratings_worker ON worker_ratings (worker_id, created_at DESC);

COMMIT;
