/**
 * Turns the app's `[{lat, lng}]` vertex array into a PostGIS polygon.
 *
 * Everything the server stores about a parcel's shape and size is derived here:
 * the client's own `areaAcres` is never trusted, because it feeds the crop
 * recommender's cost, revenue and profit figures.
 *
 * Validation needs PostGIS itself (ST_IsValid catches self-intersections that no
 * amount of JS point-checking will), so this takes a `pg` client or pool and runs
 * one query. Pass the transaction's client when writing, so the geometry that was
 * measured is the geometry that gets stored.
 */

const MIN_POINTS = 3;

// Matches the agro service's boundary cap, and stops a hostile array from
// building a multi-megabyte WKT string.
const MAX_POINTS = 1000;

// One international acre, in square metres. Kept in step with migration 010.
const SQ_METRES_PER_ACRE = 4046.8564224;

/**
 * A 422 in the shape validate.middleware produces, so the Flutter client finds it
 * through `AppException.errorFor('coordinates')`.
 */
function geometryError(message) {
  const err = new Error(message);
  err.statusCode = 422;
  err.errors = [{ field: 'coordinates', message }];
  return err;
}

function isFinitePoint(pt) {
  return pt !== null
    && typeof pt === 'object'
    && Number.isFinite(pt.lat)
    && Number.isFinite(pt.lng)
    && pt.lat >= -90 && pt.lat <= 90
    && pt.lng >= -180 && pt.lng <= 180;
}

/**
 * Validate the vertex array and return a closed ring. Throws a 422 on anything
 * that cannot become a polygon before PostGIS is involved.
 */
function toRing(coordinates) {
  if (!Array.isArray(coordinates)) {
    throw geometryError('The parcel boundary must be a list of points.');
  }
  if (coordinates.some((pt) => !isFinitePoint(pt))) {
    throw geometryError('Every boundary point needs a numeric lat and lng within range.');
  }
  if (coordinates.length < MIN_POINTS) {
    throw geometryError(
      `A parcel boundary needs at least ${MIN_POINTS} points — ${coordinates.length} given.`,
    );
  }
  if (coordinates.length > MAX_POINTS) {
    throw geometryError(
      `A parcel boundary can have at most ${MAX_POINTS} points — ${coordinates.length} given.`,
    );
  }

  const distinct = new Set(coordinates.map((pt) => `${pt.lat},${pt.lng}`));
  if (distinct.size < MIN_POINTS) {
    throw geometryError(
      `A parcel boundary needs at least ${MIN_POINTS} different points — the ones given repeat.`,
    );
  }

  const ring = coordinates.map((pt) => ({ lat: pt.lat, lng: pt.lng }));
  const first = ring[0];
  const last = ring[ring.length - 1];
  if (first.lat !== last.lat || first.lng !== last.lng) ring.push({ ...first });
  return ring;
}

/**
 * @param {{query: Function}} client - pool, or the client of an open transaction
 * @param {Array<{lat: number, lng: number}>} coordinates
 * @returns {Promise<{geojson: string, areaAcres: number, wkt: string}>}
 * @throws a 422 (with `errors[].field === 'coordinates'`) on any unusable shape
 */
async function buildBoundary(client, coordinates) {
  const ring = toRing(coordinates);
  // WKT is (x y) = (longitude latitude). Passed as a parameter, never concatenated
  // into the statement; the numbers are already known to be finite and in range.
  const wkt = `LINESTRING(${ring.map((p) => `${p.lng} ${p.lat}`).join(', ')})`;

  let row;
  try {
    const result = await client.query(
      `WITH ring AS (SELECT ST_MakePolygon(ST_GeomFromText($1, 4326)) AS geom)
       SELECT ST_IsValid(geom)                                            AS is_valid,
              ST_IsValidReason(geom)                                      AS reason,
              ROUND(ST_Area(geom::geography)::numeric / 4046.8564224, 3)  AS area_acres,
              ST_AsGeoJSON(geom)                                          AS geojson,
              ST_AsText(geom)                                             AS wkt
         FROM ring`,
      [wkt],
    );
    row = result.rows[0];
  } catch (err) {
    // A collapsed or zero-length ring raises inside PostGIS rather than coming
    // back as invalid. It is still the user's drawing that is wrong, not ours.
    throw geometryError('That boundary is not a usable shape. Please redraw the parcel.');
  }

  if (!row || !row.is_valid) {
    const reason = row ? String(row.reason || '') : '';
    throw geometryError(
      /self-intersection/i.test(reason)
        ? 'Boundary lines cross each other. Please redraw the parcel.'
        : `The parcel boundary is not a valid shape (${reason || 'unknown reason'}). Please redraw it.`,
    );
  }

  return {
    geojson: row.geojson,
    wkt: row.wkt,
    areaAcres: Number(row.area_acres),
  };
}

module.exports = { buildBoundary, geometryError, MIN_POINTS, MAX_POINTS, SQ_METRES_PER_ACRE };
