-- =============================================================================
-- Migration 010: real polygons for parcel boundaries
--   `coordinates` JSONB stays as the app's wire format; `boundary` is the
--   authoritative geometry the server measures and validates against. Area is
--   derived from it, so a client can no longer dictate its own acreage.
--
--   migrate.js replays every file on each run, so this must stay idempotent:
--   the backfill only touches rows whose boundary is still NULL, and the area
--   recompute always lands on the same number.
-- =============================================================================

BEGIN;

CREATE EXTENSION IF NOT EXISTS postgis;

ALTER TABLE parcels ADD COLUMN IF NOT EXISTS boundary geometry(Polygon, 4326);

CREATE INDEX IF NOT EXISTS idx_parcels_boundary ON parcels USING GIST (boundary);

-- ---------------------------------------------------------------------------
-- Backfill boundary from the existing coordinates array.
--
-- Rows written before this migration were never validated, so some of them are
-- expected to be unusable (too few points, a ring that crosses itself). Each row
-- is converted in its own sub-transaction: a bad row is counted and left with a
-- NULL boundary instead of aborting the whole migration.
-- ---------------------------------------------------------------------------
DO $backfill$
DECLARE
  r            RECORD;
  pts          geometry[];
  distinct_pts INT;
  bad_pts      INT;
  poly         geometry;
  repaired     geometry;
  n_filled     INT := 0;
  n_skipped    INT := 0;
  n_repaired   INT := 0;
BEGIN
  FOR r IN
    SELECT id, coordinates
    FROM parcels
    WHERE boundary IS NULL
      AND coordinates IS NOT NULL
      AND jsonb_typeof(coordinates) = 'array'
  LOOP
    BEGIN
      -- ST_MakePoint takes (x, y) = (longitude, latitude). Getting this the
      -- wrong way round puts every Pakistani parcel off the coast of Somalia.
      SELECT array_agg(pt ORDER BY ord) FILTER (WHERE pt IS NOT NULL),
             count(DISTINCT key) FILTER (WHERE pt IS NOT NULL),
             count(*) FILTER (WHERE pt IS NULL)
        INTO pts, distinct_pts, bad_pts
      FROM (
        SELECT ord,
               (e->>'lat') || ',' || (e->>'lng') AS key,
               CASE WHEN jsonb_typeof(e) = 'object'
                     AND jsonb_typeof(e->'lat') = 'number'
                     AND jsonb_typeof(e->'lng') = 'number'
                    -- The cast is nested so it never runs on a non-number.
                    THEN CASE WHEN (e->>'lat')::float8 BETWEEN -90  AND 90
                               AND (e->>'lng')::float8 BETWEEN -180 AND 180
                              THEN ST_SetSRID(
                                     ST_MakePoint((e->>'lng')::float8,
                                                  (e->>'lat')::float8), 4326)
                         END
               END AS pt
        FROM jsonb_array_elements(r.coordinates) WITH ORDINALITY AS t(e, ord)
      ) s;

      -- A row with an unusable vertex is skipped whole. Dropping the bad point
      -- and keeping the rest would store a boundary the owner never drew, and
      -- then quietly bill a crop plan against its made-up acreage.
      IF bad_pts > 0 OR pts IS NULL OR distinct_pts < 3 THEN
        n_skipped := n_skipped + 1;
        CONTINUE;
      END IF;

      -- Close the ring if the app stored it open (it usually does).
      IF NOT ST_Equals(pts[1], pts[array_length(pts, 1)]) THEN
        pts := pts || pts[1];
      END IF;

      poly := ST_MakePolygon(ST_MakeLine(pts));

      IF NOT ST_IsValid(poly) THEN
        repaired := ST_CollectionExtract(ST_MakeValid(poly), 3);
        IF ST_GeometryType(repaired) = 'ST_Polygon' THEN
          poly := repaired;
        ELSIF ST_GeometryType(repaired) = 'ST_MultiPolygon'
              AND ST_NumGeometries(repaired) = 1 THEN
          poly := ST_GeometryN(repaired, 1);
        ELSE
          -- Repairing split it into several rings (or nothing): there is no
          -- single honest polygon here, so leave it for the owner to redraw.
          n_skipped := n_skipped + 1;
          CONTINUE;
        END IF;
        n_repaired := n_repaired + 1;
      END IF;

      UPDATE parcels SET boundary = ST_SetSRID(poly, 4326) WHERE id = r.id;
      n_filled := n_filled + 1;

    EXCEPTION WHEN OTHERS THEN
      -- Degenerate rings (zero-length lines, collapsed rings) raise inside
      -- PostGIS rather than returning false. Count them and move on.
      n_skipped := n_skipped + 1;
      RAISE NOTICE '010: parcel % skipped: %', r.id, SQLERRM;
    END;
  END LOOP;

  RAISE NOTICE '010: boundary backfill -- % filled (% repaired), % skipped (boundary left NULL)',
               n_filled, n_repaired, n_skipped;
END
$backfill$;

-- ---------------------------------------------------------------------------
-- The area becomes a derived value. Geodesic, so it is correct at any latitude.
-- ---------------------------------------------------------------------------
UPDATE parcels
   SET area_acres = ROUND((ST_Area(boundary::geography) / 4046.8564224)::numeric, 3)
 WHERE boundary IS NOT NULL
   AND area_acres IS DISTINCT FROM
       ROUND((ST_Area(boundary::geography) / 4046.8564224)::numeric, 3);

-- ---------------------------------------------------------------------------
-- The agro service logs in as agro_kb with search_path = agro_kb, so it cannot
-- see the PostGIS functions installed into public. The role only exists where
-- postgres/init/10-agro-kb.sql ran, or where someone created it by hand.
--
-- Both scopes are set. A per-database setting overrides the role-wide one, so
-- setting only the role-wide one silently does nothing on a machine where the
-- role was set up by hand with `ALTER ROLE ... IN DATABASE ... SET search_path`.
-- ---------------------------------------------------------------------------
DO $grant$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'agro_kb') THEN
    EXECUTE 'ALTER ROLE agro_kb SET search_path = agro_kb, public';
    EXECUTE format('ALTER ROLE agro_kb IN DATABASE %I SET search_path = agro_kb, public',
                   current_database());
    RAISE NOTICE '010: search_path for role agro_kb set to "agro_kb, public" (role-wide and in %)',
                 current_database();
  END IF;
END
$grant$;

COMMIT;
