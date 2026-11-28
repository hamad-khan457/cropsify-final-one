/**
 * The satellite strategy, tested step by step, in the order it runs:
 *
 *   1  Boundary from PostGIS
 *   2  Trim the edges
 *   3  NDVI and NDMI per pixel (inside the trimmed boundary)
 *   4  Remove the healthy pixels
 *   5  DBSCAN model → clusters and centroids
 *   6  Compare each zone with the rest of the field and the last pass
 *   7  Investigation task for the manager, at the centroid
 *
 * Each describe block is one step and checks only what that step promises.
 * Steps 3–6 run in the satellite microservice (ml/satellite-service); here they
 * are driven through it on a real parcel's PostGIS grid, so the Node side, the
 * service and PostGIS are checked together. The service's own unit tests are in
 * ml/satellite-service/tests. The last block runs all seven through the real job.
 * Imagery is synthetic: pixel centres on the parcel's real 10 m UTM grid, with
 * invented index values, so every expected number is known in advance.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const repo = require('../src/modules/satellite/satellite.repository');
const strategy = require('../src/modules/satellite/satellite.strategy');
const satelliteJobs = require('../src/jobs/satellite.jobs');

const SRID = 32643;
let owner; let manager;
let fieldId; let stripId;
let field; let grid;

// ~185 m × 222 m near Rawalpindi: about 4.1 ha, ~404 pixels at 10 m.
const FIELD = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];
// 8 m wide and 200 m long: a 5 m trim from both sides leaves nothing.
const STRIP = [
  { lat: 33.6100, lng: 73.0000 }, { lat: 33.6100, lng: 73.000086 },
  { lat: 33.6118, lng: 73.000086 }, { lat: 33.6118, lng: 73.0000 },
];

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} strategy`, `strat-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}
const post = (u, p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b);

/** Every 10 m pixel centre whose centre is inside the *untrimmed* field. */
async function gridOf(id) {
  const { rows } = await pool.query(
    `WITH b AS (SELECT ST_Transform(boundary, $2::int) AS g FROM parcels WHERE id = $1)
     SELECT ST_X(ST_Transform(ST_Centroid(c.geom), 4326)) AS lon,
            ST_Y(ST_Transform(ST_Centroid(c.geom), 4326)) AS lat,
            ST_X(ST_Centroid(c.geom)) AS e, ST_Y(ST_Centroid(c.geom)) AS n,
            ST_Distance(ST_Centroid(c.geom), ST_Boundary(b.g)) AS edge_m
     FROM b, ST_SquareGrid(10, b.g) c WHERE ST_Intersects(ST_Centroid(c.geom), b.g)`,
    [id, SRID],
  );
  return rows;
}

/** A pass over the whole untrimmed grid; `fn(pixel)` gives [ndvi, ndmi]. */
const passOf = (acquiredOn, fn) => ({
  acquiredOn,
  acquiredAt: new Date(`${acquiredOn}T05:55:00Z`),
  imageIds: [`stub_${acquiredOn}`],
  pixels: grid.map((p) => [p.lon, p.lat, ...fn(p)]),
});

// An 80 m square of stressed crop in the middle of the field: 64 pixels.
let CX; let CY;
const inPatch = (p) => Math.abs(p.e - CX) < 40 && Math.abs(p.n - CY) < 40;
const HEALTHY = () => [0.72, 0.25];
const PATCHED = (p) => (inPatch(p) ? [0.22, -0.08] : [0.72, 0.25]);

const day = (offset) => new Date(Date.now() + offset * 86400000).toISOString().slice(0, 10);

const MODEL_VERSION = 'dbscan-py-v1';

/** Steps 3–7 through the satellite service, for passes over the test field. */
const analyse = (passes, previous = null) => strategy.analyseParcel(field, passes, {
  pixelSize: 10, loadPrevious: async () => previous, now: new Date('2026-10-07T00:00:00Z'),
});
const one = async (pass, previous = null) => (await analyse([pass], previous))[0];

beforeAll(async () => {
  owner = await makeUser('landowner');
  manager = await makeUser('manager');
  fieldId = (await post(owner, '/api/v1/parcels', { name: 'Strategy field', coordinates: FIELD })).body.data.parcel.id;
  stripId = (await post(owner, '/api/v1/parcels', { name: 'Strategy strip', coordinates: STRIP })).body.data.parcel.id;
  await post(owner, '/api/v1/managers/assignments', { parcelId: fieldId, managerId: manager.id });

  field = await repo.parcelForAnalysis(fieldId, { edgeTrimM: 5 });
  grid = await gridOf(fieldId);
  const es = grid.map((p) => p.e); const ns = grid.map((p) => p.n);
  CX = Math.round(((Math.min(...es) + Math.max(...es)) / 2) / 10) * 10;
  CY = Math.round(((Math.min(...ns) + Math.max(...ns)) / 2) / 10) * 10;
});

afterAll(async () => {
  for (const id of [fieldId, stripId]) {
    if (!id) continue;
    await pool.query('DELETE FROM risk_log WHERE parcel_id = $1', [id]);
    await pool.query('DELETE FROM tasks WHERE parcel_id = $1', [id]);
    await pool.query('DELETE FROM satellite_scenes WHERE parcel_id = $1', [id]);
    await pool.query('DELETE FROM satellite_parcel_status WHERE parcel_id = $1', [id]);
  }
  for (const u of [owner, manager]) if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  await pool.end();
});

// ---------------------------------------------------------------------------
describe('step 1 — the boundary comes from PostGIS', () => {
  test('the stored polygon, its PostGIS area and its UTM zone', async () => {
    const { rows } = await pool.query(
      `SELECT ST_AsGeoJSON(boundary)::json AS b, ST_Area(boundary::geography) AS m2 FROM parcels WHERE id = $1`,
      [fieldId],
    );
    expect(field.boundary).toEqual(rows[0].b);
    expect(field.area_m2).toBeCloseTo(Number(rows[0].m2), 3);
    expect(field.srid).toBe(SRID);
  });

  test('a parcel without a boundary has nothing to analyse', async () => {
    const bare = (await post(owner, '/api/v1/parcels', { name: 'No boundary' })).body.data.parcel.id;
    expect(await repo.parcelForAnalysis(bare, { edgeTrimM: 5 })).toBeNull();
  });
});

// ---------------------------------------------------------------------------
describe('step 2 — trim the edges', () => {
  test('the trimmed boundary is 5 m inside the original all the way round', async () => {
    const { rows } = await pool.query(
      `WITH o AS (SELECT ST_Transform(boundary, $2::int) AS g FROM parcels WHERE id = $1),
            t AS (SELECT ST_Transform(ST_SetSRID(ST_GeomFromGeoJSON($3), 4326), $2::int) AS g)
       SELECT ST_Within(t.g, o.g) AS inside,
              ST_Distance(ST_Boundary(t.g), ST_Boundary(o.g)) AS closest_m,
              ST_HausdorffDistance(ST_Boundary(t.g), ST_Boundary(o.g)) AS farthest_m
       FROM o, t`,
      [fieldId, SRID, JSON.stringify({ type: 'Polygon', coordinates: [field.trim.ring] })],
    );
    expect(rows[0].inside).toBe(true);
    expect(rows[0].closest_m).toBeCloseTo(5, 1);
    // Corners of a buffered square sit √2 × 5 m from the original corners.
    expect(rows[0].farthest_m).toBeLessThan(7.2);
    expect(field.trim).toMatchObject({ requestedM: 5, appliedM: 5 });
    expect(field.trim.areaM2).toBeLessThan(field.area_m2);
  });

  test('a trim of 0 passes the stored boundary through untouched', async () => {
    const untrimmed = await repo.parcelForAnalysis(fieldId, { edgeTrimM: 0 });
    expect(untrimmed.trim.ring).toEqual(untrimmed.boundary.coordinates[0]);
    expect(untrimmed.trim.appliedM).toBe(0);
  });

  test('a parcel too narrow to trim keeps its whole boundary, and says the trim was not applied', async () => {
    const strip = await repo.parcelForAnalysis(stripId, { edgeTrimM: 5 });
    expect(strip.trim).toMatchObject({ requestedM: 5, appliedM: 0 });
    expect(strip.trim.ring).toEqual(strip.boundary.coordinates[0]);
  });
});

// ---------------------------------------------------------------------------
describe('step 3 — NDVI and NDMI per pixel, inside the trimmed field only', () => {
  test('pixels within 5 m of the edge are dropped; the rest keep their indices', async () => {
    const s3 = (await one(passOf(day(-3), HEALTHY))).step3;
    const expected = grid.filter((p) => p.edge_m > 5).length;
    expect(s3.received).toBe(grid.length);
    // ±1 for a centre sitting exactly on the trimmed line.
    expect(Math.abs(s3.pixels.length - expected)).toBeLessThanOrEqual(1);
    expect(s3.outsideTrim).toBe(grid.length - s3.pixels.length);
    expect(s3.pixels.every(([, , ndvi, ndmi]) => ndvi === 0.72 && ndmi === 0.25)).toBe(true);
    expect(s3.status).toBe('usable');
  });

  test('cloud is measured against the trimmed area, so trimming is not mistaken for cloud', async () => {
    const s3 = (await one(passOf(day(-3), HEALTHY))).step3;
    expect(s3.cloudPct).toBeLessThan(5);
  });

  test('a pass mostly lost to cloud is "cloudy" and goes no further', async () => {
    const cloudy = passOf(day(-3), HEALTHY);
    cloudy.pixels = cloudy.pixels.filter((_, i) => i % 3 === 0);
    const a = await one(cloudy);
    expect(a.step3.status).toBe('cloudy');
    expect(a.step4).toBeNull();
    expect(a.zones).toEqual([]);
  });
});

// ---------------------------------------------------------------------------
describe('step 4 — remove the healthy pixels', () => {
  // The 0.40 boundary itself (0.40 removed, 0.399 kept) is pinned in the service's tests.
  test('on the field: only the stressed square survives', async () => {
    const a = await one(passOf(day(-3), PATCHED));
    expect(a.step4.threshold).toBe(0.4);
    expect(a.step4.weakCount).toBe(64);
    expect(a.step4.removedHealthy).toBe(a.step3.pixels.length - 64);
  });
});

// ---------------------------------------------------------------------------
describe('step 5 — the DBSCAN model makes clusters and centroids', () => {
  test('the stressed square is one cluster, and its centroid is the middle of the square', async () => {
    const a = await one(passOf(day(-3), PATCHED));
    expect(a.step5.model).toBe(MODEL_VERSION);
    expect(a.zones).toHaveLength(1);
    expect(a.zones[0]).toMatchObject({ pixelCount: 64, areaHa: 0.64, modelVersion: MODEL_VERSION });
    const { rows: c } = await pool.query(
      'SELECT ST_X(g) AS e, ST_Y(g) AS n FROM ST_Transform(ST_SetSRID(ST_MakePoint($1, $2), 4326), $3::int) g',
      [a.zones[0].lng, a.zones[0].lat, SRID],
    );
    const [e, n] = [c[0].e, c[0].n];
    expect(Math.hypot(e - CX, n - CY)).toBeLessThan(0.01);
  });

  test('clusters below 0.1 ha are counted but not kept as zones', async () => {
    const speck = (p) => (Math.abs(p.e - CX) < 15 && Math.abs(p.n - CY) < 15 ? [0.2, -0.1] : [0.72, 0.25]);
    const a = await one(passOf(day(-3), speck));
    expect(a.step5.clustersFound).toBe(1);   // 9 pixels: a cluster…
    expect(a.step5.tooSmall).toBe(1);        // …but 0.09 ha
    expect(a.zones).toEqual([]);
  });
});

// ---------------------------------------------------------------------------
describe('step 6 — compare with the rest of the field and with the last pass', () => {
  test('the zone is set against the rest of the field in the same pass', async () => {
    const z = (await one(passOf(day(-3), PATCHED))).zones[0];
    expect(z.meanNdvi).toBe(0.22);
    expect(z.restMeanNdvi).toBe(0.72);
    expect(z.confirmed).toBe(true);
    expect(z.confirmation).toMatch(/0\.22 against 0\.72 in the rest of the parcel/);
  });

  test('…and against the same pixels in the previous pass', async () => {
    const before = (await one(passOf(day(-8), HEALTHY))).step3;
    const z = (await one(passOf(day(-3), PATCHED), { pixels: before.pixels, acquiredOn: day(-8) })).zones[0];
    expect(z.prevMeanNdvi).toBe(0.72);
    expect(z.prevAcquiredOn).toBe(day(-8));
    expect(z.ndviDropPct).toBeCloseTo(69.44, 1);
    expect(z.likelyCause).toBe('water_stress');
    expect(z.causeExplanation).toMatch(/^Low canopy moisture/);
  });

  test('…or against an earlier pass in the same batch', async () => {
    const [, later] = await analyse([passOf(day(-8), HEALTHY), passOf(day(-3), PATCHED)]);
    expect(later.zones[0].prevAcquiredOn).toBe(day(-8));
    expect(later.zones[0].prevMeanNdvi).toBe(0.72);
  });

  test('a field low everywhere is one big zone, compared and NOT confirmed', async () => {
    const z = (await one(passOf(day(-3), () => [0.15, -0.1]))).zones[0];
    expect(z.restShare).toBeLessThan(0.2);
    expect(z.confirmed).toBe(false);
    expect(z.confirmation).toMatch(/bare soil/);
  });
});

// ---------------------------------------------------------------------------
describe('step 7 — an investigation task for the manager, at the centroid', () => {
  test('a confirmed zone gets a task that sends the manager to its centroid', async () => {
    const z = (await one(passOf(day(-3), PATCHED))).zones[0];
    expect(z.task.taskTitle).toBe('Inspect 0.64 ha stressed patch — Strategy field');
    expect(z.task.taskInstructions).toContain(`${z.lat.toFixed(6)}, ${z.lng.toFixed(6)}`);
    expect(z.task.taskInstructions).toContain('google.com/maps');
    expect(z.task.priority).toBe('high');
  });

  test('an unconfirmed zone gets no task', async () => {
    expect((await one(passOf(day(-3), () => [0.15, -0.1]))).zones[0].task).toBeNull();
  });
});

// ---------------------------------------------------------------------------
describe('all seven steps, through the real job', () => {
  test('boundary → trim → indices → weak pixels → DBSCAN → comparison → task for the manager', async () => {
    const calls = [];
    const provider = {
      isConfigured: () => true,
      async fetchScenes(args) { calls.push(args); return [passOf(day(-8), HEALTHY), passOf(day(-3), PATCHED)]; },
    };
    const result = await satelliteJobs.pollSatellite({
      provider, parcelIds: [fieldId], intervalDays: 0, now: new Date(Date.now() + 1000),
    });
    expect(result).toMatchObject({ processed: 1, scenes: 2, zones: 1, tasksRaised: 1 });

    // Steps 1–2: the provider was asked for the trimmed boundary, not the stored one.
    expect(calls[0].ring).toEqual(field.trim.ring);
    expect(calls[0].ring).not.toEqual(field.boundary.coordinates[0]);

    // Step 3: the stored pass holds only trimmed pixels, and says how it was trimmed.
    const { rows: scenes } = await pool.query(
      `SELECT acquired_on, edge_trim_m, pixel_count FROM satellite_scenes WHERE parcel_id = $1 ORDER BY acquired_on`,
      [fieldId],
    );
    expect(scenes.map((s) => Number(s.edge_trim_m))).toEqual([5, 5]);
    expect(scenes[1].pixel_count).toBeLessThan(grid.length);

    // Steps 4–6: one zone, from the model, compared and confirmed.
    const { rows: zones } = await pool.query(
      `SELECT z.pixel_count, z.model_version, z.confirmed, z.rest_mean_ndvi, z.prev_mean_ndvi,
              ST_X(z.centroid) AS lng, ST_Y(z.centroid) AS lat, z.risk_id
       FROM satellite_zones z WHERE z.parcel_id = $1`, [fieldId],
    );
    expect(zones).toHaveLength(1);
    expect(zones[0]).toMatchObject({ pixel_count: 64, model_version: MODEL_VERSION, confirmed: true });
    expect(Number(zones[0].prev_mean_ndvi)).toBe(0.72);

    // Step 7: a task for the parcel's manager, sent to the zone's centroid.
    const { rows: tasks } = await pool.query(
      `SELECT t.assigned_to, t.source, t.instructions FROM risk_log r JOIN tasks t ON t.id = r.task_id WHERE r.id = $1`,
      [zones[0].risk_id],
    );
    expect(tasks[0]).toMatchObject({ assigned_to: manager.id, source: 'satellite' });
    expect(tasks[0].instructions).toContain(`${Number(zones[0].lat).toFixed(6)}, ${Number(zones[0].lng).toFixed(6)}`);
  });
});
