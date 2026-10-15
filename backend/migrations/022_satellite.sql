-- =============================================================================
-- Migration 022: satellite crop monitoring (Module 3 — FR3.1–FR3.5, ER8–ER10)
--
--   A scheduled job pulls Sentinel-2 surface reflectance from Google Earth Engine
--   for every parcel with a boundary, computes NDVI and NDMI per 10 m pixel, and
--   stores one scene per parcel per pass. Stressed pixels are clustered with
--   PostGIS ST_ClusterDBSCAN into zones; a zone that is confirmed anomalous files
--   a risk and raises an investigation task for the parcel's manager.
--
--   Nothing here is fetched on a client's request (CON-8): agents run on a
--   schedule and expose no controls. Every scene carries its acquisition date and
--   cloud fraction, so the app can say how old and how complete a map is rather
--   than presenting last month's pass as today's field (LI-1).
--
--   migrate.js replays every file on each run, so this must stay idempotent.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- satellite_scenes  (FR3.1, ER8 — one Sentinel-2 pass over one parcel)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS satellite_scenes (
  id              UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  parcel_id       UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,

  -- The satellite's own date and time for the pass, not when we fetched it.
  acquired_on     DATE          NOT NULL,
  acquired_at     TIMESTAMPTZ   NOT NULL,
  -- Earth Engine image ids mosaicked into this scene. A parcel near a tile edge
  -- is covered by two tiles from the same pass; they are one observation.
  image_ids       TEXT[]        NOT NULL DEFAULT '{}',

  -- 'usable' scenes feed the map, the badge and anomaly detection. A 'cloudy'
  -- scene is still stored, so "no new data since 3 March" can be explained by
  -- what the satellite actually saw rather than by silence.
  status          VARCHAR(10)   NOT NULL CHECK (status IN ('usable','cloudy')),
  -- Share of the parcel's pixels lost to cloud, shadow, cirrus or no-data.
  cloud_pct       DECIMAL(5,2)  NOT NULL,

  -- Ground size of one sampled pixel. 10 m is Sentinel-2's native red/NIR
  -- resolution; very large parcels are sampled coarser to stay within one
  -- Earth Engine response, and the zone maths must know which.
  pixel_size_m    SMALLINT      NOT NULL DEFAULT 10,
  pixel_count     INTEGER       NOT NULL DEFAULT 0,

  ndvi_mean       DECIMAL(4,3),
  ndvi_min        DECIMAL(4,3),
  ndvi_max        DECIMAL(4,3),
  ndmi_mean       DECIMAL(4,3),
  -- Share of clear pixels below the stress threshold.
  stressed_pct    DECIMAL(5,2),

  -- Every clear pixel as [lon, lat, ndvi, ndmi]. Read whole, for the health map
  -- and for clustering, and never queried into — so a compact array rather than
  -- a row per pixel, which would be thousands of rows per parcel per week.
  pixels          JSONB         NOT NULL DEFAULT '[]',

  fetched_at      TIMESTAMPTZ   NOT NULL DEFAULT NOW(),

  -- Re-running the job over the same window must not stack duplicate passes.
  UNIQUE (parcel_id, acquired_on)
);

CREATE INDEX IF NOT EXISTS idx_satellite_scenes_parcel
  ON satellite_scenes (parcel_id, acquired_on DESC);

-- ---------------------------------------------------------------------------
-- satellite_zones  (FR3.2–FR3.4, ER9–ER10 — clustered stress)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS satellite_zones (
  id              UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  parcel_id       UUID          NOT NULL REFERENCES parcels(id) ON DELETE CASCADE,
  scene_id        UUID          NOT NULL REFERENCES satellite_scenes(id) ON DELETE CASCADE,
  -- DBSCAN's cluster number within the scene, renumbered from 1.
  zone_no         SMALLINT      NOT NULL,

  boundary        geometry(MultiPolygon, 4326) NOT NULL,
  -- FE-4: where to send the manager. Stored, not recomputed, so the coordinate
  -- in the task text and the one on the map can never disagree.
  centroid        geometry(Point, 4326)        NOT NULL,
  area_ha         DECIMAL(8,3)  NOT NULL,
  pixel_count     INTEGER       NOT NULL,

  mean_ndvi       DECIMAL(4,3)  NOT NULL,
  mean_ndmi       DECIMAL(4,3),
  -- The same footprint in the previous usable scene (FR3.3 business rule:
  -- "comparison with previous week's metrics"). NULL on a parcel's first scene.
  prev_mean_ndvi  DECIMAL(4,3),
  prev_acquired_on DATE,
  ndvi_drop_pct   DECIMAL(6,2),
  -- The rest of the parcel in this same scene, for the contrast check.
  rest_mean_ndvi  DECIMAL(4,3),

  severity        VARCHAR(10)   NOT NULL CHECK (severity IN ('critical','high','medium')),
  likely_cause    VARCHAR(30)   NOT NULL,

  -- ER10 confirmation. A field that is low everywhere — bare soil, just sown,
  -- just harvested — clusters into one big "stressed" zone every week. Raising a
  -- task for that would teach a manager to ignore satellite tasks, so a zone only
  -- acts when it stands out from its surroundings or fell since the last pass.
  -- Unconfirmed zones are kept and drawn on the map; they just do not act.
  confirmed       BOOLEAN       NOT NULL,
  confirmation    TEXT          NOT NULL,

  -- The Risk Log entry this zone filed or joined. A patch that persists across
  -- passes joins the open entry for its area instead of raising a second task.
  risk_id         UUID          REFERENCES risk_log(id) ON DELETE SET NULL,

  created_at      TIMESTAMPTZ   NOT NULL DEFAULT NOW(),

  UNIQUE (scene_id, zone_no)
);

CREATE INDEX IF NOT EXISTS idx_satellite_zones_parcel
  ON satellite_zones (parcel_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_satellite_zones_boundary
  ON satellite_zones USING GIST (boundary);
CREATE INDEX IF NOT EXISTS idx_satellite_zones_risk
  ON satellite_zones (risk_id) WHERE risk_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- satellite_parcel_status  (NFR-P3 — per-parcel run state and retry)
--
--   "Failed parcels shall be flagged with a retry status and reprocessed within
--    the next 24 hours." The job reads this to decide who is due: weekly after a
--   success, a few hours after a failure.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS satellite_parcel_status (
  parcel_id             UUID          PRIMARY KEY REFERENCES parcels(id) ON DELETE CASCADE,
  last_attempt_at       TIMESTAMPTZ,
  last_success_at       TIMESTAMPTZ,
  -- Most recent pass the satellite has made over this parcel, usable or not.
  last_acquired_on      DATE,
  status                VARCHAR(10)   NOT NULL DEFAULT 'pending'
                        CHECK (status IN ('pending','ok','retry')),
  consecutive_failures  SMALLINT      NOT NULL DEFAULT 0,
  last_error            TEXT
);

-- ---------------------------------------------------------------------------
-- parcels: when the NDVI badge was last measured
--
--   ndvi_score has existed since migration 002 with nothing writing it. The
--   satellite job now does, and a badge without a date is a claim about today
--   made with last month's evidence (FR2.2 says badges update weekly).
-- ---------------------------------------------------------------------------
ALTER TABLE parcels ADD COLUMN IF NOT EXISTS ndvi_observed_on DATE;

-- ---------------------------------------------------------------------------
-- How each result was produced (strategy steps 2 and 5)
--
--   edge_trim_m: how far inside the boundary pixels had to be. Edge pixels mix
--   the crop with roads, trees and the neighbour's field, so they are trimmed;
--   0 means the parcel was too narrow to trim and every pixel was used.
--   model_version: the clustering model that drew the zone (satellite.model.js).
-- ---------------------------------------------------------------------------
ALTER TABLE satellite_scenes ADD COLUMN IF NOT EXISTS edge_trim_m DECIMAL(5,2) NOT NULL DEFAULT 0;
ALTER TABLE satellite_zones  ADD COLUMN IF NOT EXISTS model_version VARCHAR(40);

COMMIT;
