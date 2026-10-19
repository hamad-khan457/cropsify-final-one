/**
 * Integration tests for server-side parcel geometry.
 *
 * These deliberately hit a real PostGIS database: the whole point of the feature
 * is that ST_IsValid and the geodesic ST_Area decide the outcome, and neither can
 * be faked usefully. See tests/setup.js for how the database is selected.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

// Rawalpindi. Far enough from 0,0 that swapped axes land in the Indian Ocean
// rather than somewhere that still looks plausible.
const ORIGIN = { lat: 33.6, lng: 73.0 };
const SIDE_METRES = 200;
const SQ_METRES_PER_ACRE = 4046.8564224;

// Pakistan's bounding box, used to prove lat and lng did not get swapped.
const PK_BBOX = { minLon: 60.5, maxLon: 77.9, minLat: 23.5, maxLat: 37.1 };

const METRES_PER_DEG_LAT = 111320;
const dLat = SIDE_METRES / METRES_PER_DEG_LAT;
const dLng = SIDE_METRES / (METRES_PER_DEG_LAT * Math.cos((ORIGIN.lat * Math.PI) / 180));

/** A ~200 m square, counter-clockwise, left open the way the app sends it. */
function square(scale = 1) {
  const h = (dLat * scale) / 2;
  const w = (dLng * scale) / 2;
  return [
    { lat: ORIGIN.lat - h, lng: ORIGIN.lng - w },
    { lat: ORIGIN.lat - h, lng: ORIGIN.lng + w },
    { lat: ORIGIN.lat + h, lng: ORIGIN.lng + w },
    { lat: ORIGIN.lat + h, lng: ORIGIN.lng - w },
  ];
}

const expectedAcres = (scale = 1) => ((SIDE_METRES * scale) ** 2) / SQ_METRES_PER_ACRE;

/** The two diagonals cross: a shape the old server happily stored. */
function bowtie() {
  const [sw, se, ne, nw] = square();
  return [sw, ne, se, nw];
}

let token;
let userId;

beforeAll(async () => {
  try {
    await pool.query('SELECT postgis_version()');
  } catch (err) {
    throw new Error(
      `These tests need a PostGIS database at ${process.env.DB_HOST}:${process.env.DB_PORT}/`
      + `${process.env.DB_NAME} (docker compose up -d postgres). Original error: ${err.message}`,
    );
  }

  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ('Geometry Test', $1, 'x', 'landowner', TRUE)
     RETURNING id, role, email`,
    [`geometry-test-${Date.now()}@example.test`],
  );
  userId = rows[0].id;
  token = signAccessToken({ sub: rows[0].id, role: rows[0].role, email: rows[0].email });
});

afterAll(async () => {
  // parcels and crop_history cascade from the user.
  if (userId) await pool.query('DELETE FROM users WHERE id = $1', [userId]);
  await pool.end();
});

const post = (body) => request(app)
  .post('/api/v1/parcels')
  .set('Authorization', `Bearer ${token}`)
  .send(body);

const patch = (id, body) => request(app)
  .patch(`/api/v1/parcels/${id}`)
  .set('Authorization', `Bearer ${token}`)
  .send(body);

/** The field-level errors the Flutter client reads as `fieldErrors`. */
const fieldErrors = (res) => res.body.errors || [];
const coordinateError = (res) => fieldErrors(res).find((e) => e.field === 'coordinates');

describe('POST /api/v1/parcels - the boundary is measured, not trusted', () => {
  it('stores a valid square with the correct area and the right axis order', async () => {
    const res = await post({ name: 'Square near Rawalpindi', coordinates: square() });
    expect(res.status).toBe(201);

    const parcel = res.body.data.parcel;
    const drift = Math.abs(Number(parcel.area_acres) - expectedAcres()) / expectedAcres();
    expect(drift).toBeLessThan(0.01);

    // The boundary column is the server's own copy and must not leak to clients.
    expect(parcel).not.toHaveProperty('boundary');
    // The app still gets its polygon back in the format it sent.
    expect(parcel.coordinates).toHaveLength(square().length);

    const { rows } = await pool.query(
      `SELECT ST_X(ST_Centroid(boundary)) AS lon,
              ST_Y(ST_Centroid(boundary)) AS lat,
              ST_IsValid(boundary)        AS valid,
              ST_SRID(boundary)           AS srid
         FROM parcels WHERE id = $1`,
      [parcel.id],
    );
    const stored = rows[0];
    expect(stored.valid).toBe(true);
    expect(stored.srid).toBe(4326);
    // ST_MakePoint(lng, lat): swap these and the centroid leaves Pakistan.
    expect(stored.lon).toBeGreaterThan(PK_BBOX.minLon);
    expect(stored.lon).toBeLessThan(PK_BBOX.maxLon);
    expect(stored.lat).toBeGreaterThan(PK_BBOX.minLat);
    expect(stored.lat).toBeLessThan(PK_BBOX.maxLat);
  });

  it('rejects a self-intersecting boundary with a 422 on coordinates', async () => {
    const res = await post({ name: 'Bowtie', coordinates: bowtie() });
    expect(res.status).toBe(422);
    expect(coordinateError(res)).toBeDefined();
    expect(coordinateError(res).message).toMatch(/cross each other/i);
  });

  it('rejects a two-point boundary with a 422 on coordinates', async () => {
    const res = await post({ name: 'Two points', coordinates: square().slice(0, 2) });
    expect(res.status).toBe(422);
    expect(coordinateError(res)).toBeDefined();
    expect(coordinateError(res).message).toMatch(/at least 3 points/i);
  });

  it('ignores a client-sent areaAcres and returns its own measurement', async () => {
    const res = await post({ name: 'Inflated claim', areaAcres: 500, coordinates: square() });
    expect(res.status).toBe(201);

    const parcel = res.body.data.parcel;
    expect(Number(parcel.area_acres)).toBeLessThan(100);
    const drift = Math.abs(Number(parcel.area_acres) - expectedAcres()) / expectedAcres();
    expect(drift).toBeLessThan(0.01);

    const { rows } = await pool.query('SELECT area_acres FROM parcels WHERE id = $1', [parcel.id]);
    expect(Number(rows[0].area_acres)).toBe(Number(parcel.area_acres));
  });
});

describe('PATCH /api/v1/parcels/:id - redrawing recomputes, everything else does not', () => {
  let parcelId;
  let originalArea;

  beforeEach(async () => {
    const res = await post({ name: 'Patch subject', coordinates: square() });
    expect(res.status).toBe(201);
    parcelId = res.body.data.parcel.id;
    originalArea = Number(res.body.data.parcel.area_acres);
  });

  it('recomputes the area when new coordinates are sent', async () => {
    // Twice the side is four times the area -- this is the bug where the old
    // boundary's acreage survived an edit.
    const res = await patch(parcelId, { coordinates: square(2) });
    expect(res.status).toBe(200);

    const area = Number(res.body.data.parcel.area_acres);
    const drift = Math.abs(area - expectedAcres(2)) / expectedAcres(2);
    expect(drift).toBeLessThan(0.01);
    expect(area).toBeGreaterThan(originalArea * 3.5);
  });

  it('leaves the area and the boundary alone when coordinates are absent', async () => {
    const res = await patch(parcelId, { name: 'Renamed only', areaAcres: 500 });
    expect(res.status).toBe(200);
    expect(res.body.data.parcel.name).toBe('Renamed only');
    expect(Number(res.body.data.parcel.area_acres)).toBe(originalArea);

    const { rows } = await pool.query(
      'SELECT area_acres, ST_Area(boundary::geography) AS sq_m FROM parcels WHERE id = $1',
      [parcelId],
    );
    expect(Number(rows[0].area_acres)).toBe(originalArea);
    expect(Number(rows[0].sq_m)).toBeGreaterThan(0);
  });

  it('rejects a redraw into a self-intersecting shape and keeps the old area', async () => {
    const res = await patch(parcelId, { coordinates: bowtie() });
    expect(res.status).toBe(422);
    expect(coordinateError(res)).toBeDefined();

    const { rows } = await pool.query('SELECT area_acres FROM parcels WHERE id = $1', [parcelId]);
    expect(Number(rows[0].area_acres)).toBe(originalArea);
  });

  it('corrects the soil details, and clears a value entered by mistake', async () => {
    await patch(parcelId, { phLevel: 8.9, nitrogen: 120, phosphorus: 60, potassium: 60 });

    const res = await patch(parcelId, {
      soilType: 'sandy', phLevel: 7.4, irrigation: 'tubewell',
      nitrogen: null, phosphorus: null, potassium: null,
    });
    expect(res.status).toBe(200);
    const parcel = res.body.data.parcel;
    expect(parcel.soil_type).toBe('sandy');
    expect(Number(parcel.ph_level)).toBe(7.4);
    expect(parcel.irrigation).toBe('tubewell');
    expect(parcel.nitrogen).toBeNull();
    expect(parcel.potassium).toBeNull();
    expect(Number(parcel.area_acres)).toBe(originalArea);
  });

  it('rejects an impossible pH on the field, and changes nothing', async () => {
    const res = await patch(parcelId, { phLevel: 15, soilType: 'clay' });
    expect(res.status).toBe(422);
    expect(fieldErrors(res).find((e) => e.field === 'phLevel')).toBeDefined();

    const { rows } = await pool.query('SELECT soil_type FROM parcels WHERE id = $1', [parcelId]);
    expect(rows[0].soil_type).not.toBe('clay');
  });
});
