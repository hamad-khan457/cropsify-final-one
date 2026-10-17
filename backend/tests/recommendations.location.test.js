/**
 * Placing a parcel by its location text.
 *
 * Each comma-separated part of the location may be the district. With a boundary
 * the agro service never rejects an unknown name: it places the parcel by its
 * coordinates and warns. That placement is kept only when no part of the
 * location names a district the knowledge base knows.
 *
 * A stub HTTP server stands in for the agro service (see prices.test.js); it
 * knows one district, Islamabad.
 */
const http = require('http');
const request = require('supertest');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

let app; let stub; let calls; let owner;

const SQUARE = [
  { lat: 33.6200, lng: 73.1000 }, { lat: 33.6200, lng: 73.1020 },
  { lat: 33.6220, lng: 73.1020 }, { lat: 33.6220, lng: 73.1000 },
];

function reply(body) {
  const known = (body.district || '').toLowerCase() === 'islamabad';
  if (known) {
    return [200, { resolution: { district: 'Islamabad', province: 'Islamabad Capital Territory',
      method: 'district name' }, recommendations: [], warnings: [] }];
  }
  if (!body.boundary) {
    return [404, { detail: `unknown district '${body.district}'` }];
  }
  return [200, {
    resolution: { district: 'Islamabad', province: 'Islamabad Capital Territory',
      method: 'boundary centroid, nearest district centroid' },
    recommendations: [],
    warnings: [`district '${body.district}' is not in the knowledge base; `
      + 'the parcel was placed by its coordinates instead'],
  }];
}

const post = (p, b) => request(app).post(p).set('Authorization', `Bearer ${owner.token}`).send(b);

async function recommend(location, coordinates) {
  const parcel = await post('/api/v1/parcels', { name: `Loc ${location}`, location, coordinates });
  expect(parcel.status).toBe(201);
  calls = [];
  const res = await post('/api/v1/recommendations', { parcelId: parcel.body.data.parcel.id });
  return res;
}

beforeAll(async () => {
  stub = http.createServer((req, res) => {
    let body = '';
    req.on('data', (c) => { body += c; });
    req.on('end', () => {
      const parsed = body ? JSON.parse(body) : {};
      calls.push(parsed);
      const [status, payload] = reply(parsed);
      res.writeHead(status, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(payload));
    });
  });
  await new Promise((resolve) => stub.listen(0, '127.0.0.1', resolve));
  // agro.client reads these when it is first required, so before the app is.
  process.env.AGRO_SERVICE_URL = `http://127.0.0.1:${stub.address().port}`;
  process.env.AGRO_RECOMMEND_TOKEN = 'recommend-token';
  app = require('../src/app');
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ('loc owner', $1, 'x', 'landowner', TRUE) RETURNING id, role, email`,
    [`loc-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`],
  );
  const u = rows[0];
  owner = { id: u.id, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
});

afterAll(async () => {
  if (owner?.id) await pool.query('DELETE FROM users WHERE id = $1', [owner.id]);
  await new Promise((resolve) => stub.close(resolve));
  await pool.end();
});

describe('POST /api/v1/recommendations - placing the parcel', () => {
  it('with a boundary, a later part of the location that names a district wins', async () => {
    const res = await recommend('Pir Sohawa, Islamabad', SQUARE);
    expect(res.status).toBe(201);
    expect(calls.map((c) => c.district)).toEqual(['Pir Sohawa', 'Islamabad']);
    const rec = res.body.data.recommendation;
    expect(rec.request.district).toBe('Islamabad');
    expect(rec.warnings).toEqual([]);
  });

  it('with a boundary and no known part, keeps the first placement by coordinates', async () => {
    const res = await recommend('Pir Sohawa, Nowhere', SQUARE);
    expect(res.status).toBe(201);
    expect(calls.map((c) => c.district)).toEqual(['Pir Sohawa', 'Nowhere']);
    const rec = res.body.data.recommendation;
    expect(rec.request.district).toBe('Pir Sohawa');
    expect(rec.resolution.method).toMatch(/centroid/);
  });

  it('a known first part is one call', async () => {
    const res = await recommend('Islamabad, Pakistan', SQUARE);
    expect(res.status).toBe(201);
    expect(calls.map((c) => c.district)).toEqual(['Islamabad']);
  });

  it('without a boundary, an unknown part is skipped by its 404', async () => {
    const res = await recommend('Pir Sohawa, Islamabad');
    expect(res.status).toBe(201);
    expect(calls.map((c) => c.district)).toEqual(['Pir Sohawa', 'Islamabad']);
  });
});
