/**
 * Disease scans (FR6.1–FR6.3).
 *
 * Inference happens on the phone, so there is no model to test here. What there
 * is, is a write that takes a client-supplied `parcelId` — and that is the part
 * worth guarding: without a check, anyone could file a scan against a stranger's
 * land and have "late blight detected" appear in that owner's parcel record.
 *
 * The other thing asserted is honesty about scope: history is per user, because
 * a scan is a person's observation, not a property of the parcel.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

let owner; let manager; let stranger;
let parcelId; let strangerParcelId;

const SQUARE = [
  { lat: 33.7190, lng: 73.0590 }, { lat: 33.7190, lng: 73.0610 },
  { lat: 33.7210, lng: 73.0610 }, { lat: 33.7210, lng: 73.0590 },
];

/** What the Flutter client's ScanResultModel.toSubmitJson() puts on the wire. */
const RESULT = {
  disease: 'Wheat Yellow Rust',
  rawLabel: 'wheat__yellow_rust',
  confidence: 91.4,
  status: 'danger',
  crop: 'wheat',
  top5: [
    { disease: 'Wheat Yellow Rust', raw_label: 'wheat__yellow_rust', confidence: 91.4, status: 'danger' },
    { disease: 'Wheat Brown Rust', raw_label: 'wheat__brown_rust', confidence: 5.1, status: 'warning' },
  ],
};

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} scan`, `scan-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get: (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

beforeAll(async () => {
  await pool.query('SELECT postgis_version()');
  owner = await makeUser('landowner');
  manager = await makeUser('manager');
  stranger = await makeUser('landowner');

  parcelId = (await as(owner).post('/api/v1/parcels',
    { name: 'Scan plot', coordinates: SQUARE })).body.data.parcel.id;
  strangerParcelId = (await as(stranger).post('/api/v1/parcels',
    { name: 'Not yours', coordinates: SQUARE })).body.data.parcel.id;

  // view_only on purpose: a manager who may only look at a parcel is exactly the
  // person who should be able to report disease on it.
  await as(owner).post('/api/v1/managers/assignments',
    { parcelId, managerId: manager.id, permissionLevel: 'view_only' });
});

afterAll(async () => {
  for (const u of [owner, manager, stranger]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

describe('POST /scan/predict', () => {
  it('records what the phone computed and gives it an id', async () => {
    const res = await as(owner).post('/api/v1/scan/predict', { ...RESULT, parcelId });
    expect(res.status).toBe(200);

    // A flat body, not the {success,data} envelope — this endpoint predates it
    // and the Dart client parses it directly. Changing that breaks the app.
    expect(res.body.id).toBeTruthy();
    expect(res.body.disease).toBe('Wheat Yellow Rust');
    expect(res.body.raw_label).toBe('wheat__yellow_rust');
    // A number, not the string pg hands back for DECIMAL.
    expect(res.body.confidence).toBe(91.4);
    expect(res.body.top5).toHaveLength(2);
  });

  it('accepts a scan with no parcel at all', async () => {
    const res = await as(owner).post('/api/v1/scan/predict', RESULT);
    expect(res.status).toBe(200);
    expect(res.body.id).toBeTruthy();
  });

  it('lets a view_only manager report disease on a parcel they can only read', async () => {
    const res = await as(manager).post('/api/v1/scan/predict', { ...RESULT, parcelId });
    expect(res.status).toBe(200);
  });

  it('refuses a parcel the caller cannot reach, as a 404', async () => {
    const res = await as(owner).post('/api/v1/scan/predict',
      { ...RESULT, parcelId: strangerParcelId });

    // 404 rather than 403: a 403 would confirm the parcel exists and belongs to
    // someone, which is more than a stranger should learn.
    expect(res.status).toBe(404);

    // And nothing was written against it.
    const { rows } = await pool.query(
      'SELECT count(*)::int AS n FROM scans WHERE parcel_id = $1', [strangerParcelId]);
    expect(rows[0].n).toBe(0);
  });

  it('rejects a confidence outside 0–100 and an invented status', async () => {
    const bad = await as(owner).post('/api/v1/scan/predict',
      { ...RESULT, confidence: 140, status: 'doomed' });

    expect(bad.status).toBe(422);
    const fields = bad.body.errors.map((e) => e.field);
    expect(fields).toContain('confidence');
    expect(fields).toContain('status');
  });
});

describe('GET /scan/history', () => {
  it('returns the caller’s own scans, newest first', async () => {
    const res = await as(owner).get('/api/v1/scan/history');
    expect(res.status).toBe(200);

    const scans = res.body.data.scans;
    expect(scans.length).toBeGreaterThanOrEqual(2);
    expect(typeof scans[0].confidence).toBe('number');

    const times = scans.map((s) => new Date(s.created_at).getTime());
    expect([...times].sort((a, b) => b - a)).toEqual(times);
  });

  it('does not show one user the scans another recorded on the same parcel', async () => {
    // The manager filed a scan on this owner's parcel above. A scan is a person's
    // observation, so it stays in their own history — the parcel record is where
    // shared evidence belongs, and that is a separate question from this feed.
    const mine = (await as(owner).get('/api/v1/scan/history')).body.data.scans;
    const theirs = (await as(manager).get('/api/v1/scan/history')).body.data.scans;

    expect(theirs.length).toBe(1);
    expect(mine.map((s) => s.id)).not.toContain(theirs[0].id);
  });
});
