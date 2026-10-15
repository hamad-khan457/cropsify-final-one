/**
 * Market prices: the read endpoints the app uses, and the AMIS import job.
 *
 * The agro service is not running in tests, so a stub HTTP server stands in for it
 * and records what the gateway sent. What is under test here is the gateway's half:
 * who may read, what is validated before a request leaves, which token and actor
 * each call carries, and that a failed import is a failed job.
 */
const http = require('http');
const request = require('supertest');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

let app; let stub; let calls; let reply; let importMarketPrices; let ACTOR;
let owner; let manager; let worker;

const BOARD = {
  province: 'Punjab', as_of: '2026-10-14',
  prices: [{ crop_id: 'wheat', crop_name: 'Wheat', status: 'live', price_pkr_per_40kg: 4700 }],
};

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} px`, `px-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, role: u.role, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const get = (u, p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`);

beforeAll(async () => {
  stub = http.createServer((req, res) => {
    let body = '';
    req.on('data', (c) => { body += c; });
    req.on('end', () => {
      calls.push({ method: req.method, url: req.url, token: req.headers['x-service-token'],
                   body: body ? JSON.parse(body) : undefined });
      const [status, payload] = reply(req);
      res.writeHead(status, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(payload));
    });
  });
  await new Promise((resolve) => stub.listen(0, '127.0.0.1', resolve));
  // agro.client reads these when it is first required, so before the app is.
  process.env.AGRO_SERVICE_URL = `http://127.0.0.1:${stub.address().port}`;
  process.env.AGRO_RECOMMEND_TOKEN = 'recommend-token';
  process.env.AGRO_ADMIN_TOKEN = 'admin-token';
  app = require('../src/app');
  ({ importMarketPrices, ACTOR } = require('../src/jobs/price.jobs'));
  [owner, manager, worker] = await Promise.all(['landowner', 'manager', 'worker'].map(makeUser));
});

beforeEach(() => {
  calls = [];
  reply = () => [200, BOARD];
});

afterAll(async () => {
  for (const u of [owner, manager, worker]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await new Promise((resolve) => stub.close(resolve));
  await pool.end();
});

describe('GET /api/v1/prices', () => {
  it('serves the board to landowners and managers in the envelope', async () => {
    for (const u of [owner, manager]) {
      const res = await get(u, '/api/v1/prices?province=Punjab');
      expect(res.status).toBe(200);
      expect(res.body).toMatchObject({ success: true, data: BOARD });
    }
    expect(calls.map((c) => c.url)).toEqual(['/api/v1/prices?province=Punjab', '/api/v1/prices?province=Punjab']);
  });

  it('refuses a worker at the API, not just in the UI', async () => {
    expect((await get(worker, '/api/v1/prices')).status).toBe(403);
    expect(calls).toHaveLength(0);
  });

  it('never sends the admin token on a read', async () => {
    await get(owner, '/api/v1/prices/wheat/history?days=30');
    expect(calls[0]).toMatchObject({ url: '/api/v1/prices/wheat/history?days=30', token: 'recommend-token' });
  });

  it.each([
    ['/api/v1/prices?province=Narnia', 'province'],
    ['/api/v1/prices/WHEAT;drop/markets', 'cropId'],
    ['/api/v1/prices/wheat/history?days=0', 'days'],
    ['/api/v1/prices/wheat/markets?on=yesterday', 'on'],
  ])('rejects %s with a field error before calling the service', async (path, field) => {
    const res = await get(owner, path);
    expect(res.status).toBe(422);
    expect(res.body.errors.map((e) => e.field)).toContain(field);
    expect(calls).toHaveLength(0);
  });

  it("passes the service's 404 for an unknown crop through", async () => {
    reply = () => [404, { detail: "unknown crop 'mango'" }];
    const res = await get(owner, '/api/v1/prices/mango/markets');
    expect(res.status).toBe(404);
    expect(res.body.message).toContain('mango');
  });
});

describe('import_market_prices job', () => {
  it('asks the agro service to import, as the system and with the admin token', async () => {
    reply = () => [200, {
      price_dates: ['2026-10-14'], quotes_stored: 249, prices_created: ['wheat'], prices_updated: [],
      prices_unchanged: [], commodities_failed: { 5: 'timed out' }, skipped: {},
    }];
    const detail = await importMarketPrices();
    expect(calls).toEqual([{
      method: 'POST', url: '/api/v1/admin/training/prices/import-amis', token: 'admin-token',
      body: { admin_user_id: ACTOR },
    }]);
    expect(detail).toMatchObject({ created: ['wheat'], quotesStored: 249, failed: { 5: 'timed out' } });
  });

  it('fails the run when AMIS could not be read, so job_runs says so', async () => {
    reply = () => [502, { detail: 'AMIS.pk could not be read' }];
    await expect(importMarketPrices()).rejects.toMatchObject({ statusCode: 502 });
  });
});
