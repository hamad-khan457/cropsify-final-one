/**
 * Disease treatment record, follow-up, recurrence and prevention (M6 FE-5, FE-6).
 *
 * The rules worth guarding:
 *  - a treatment can only be filed against a scan the caller can reach, and its
 *    parcel comes from the scan, never the request;
 *  - the record is append-only at the database, not only for want of a route;
 *  - an effectiveness rating is 1–5, reported as a field error otherwise;
 *  - recurrence counts seasons the way Pakistani farming does, so December and
 *    February are one Rabi season, not two;
 *  - prevention advice exists only where the parcel has history behind it.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const scanService = require('../src/modules/scan/scan.service');
const scanJobs = require('../src/jobs/scan.jobs');

let owner; let viewer; let stranger;
let parcelId; let historyParcelId; let strangerParcelId;
let scanId; let strangerScanId;

const SQUARE = [
  { lat: 33.7190, lng: 73.0590 }, { lat: 33.7190, lng: 73.0610 },
  { lat: 33.7210, lng: 73.0610 }, { lat: 33.7210, lng: 73.0590 },
];

const RUST = {
  disease: 'Wheat Yellow Rust',
  rawLabel: 'wheat__yellow_rust',
  confidence: 91.4,
  status: 'danger',
  crop: 'wheat',
  top5: [],
};

const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(64, 1)]);

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} treat`, `treat-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get: (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

/** A scan with a chosen timestamp, written directly: the API stamps NOW(). */
async function scanAt(parcel, when, overrides = {}) {
  const s = { ...RUST, ...overrides };
  const { rows } = await pool.query(
    `INSERT INTO scans (user_id, parcel_id, crop, disease, raw_label, confidence, status, top5, created_at)
     VALUES ($1,$2,$3,$4,$5,$6,$7,'[]',$8) RETURNING id`,
    [owner.id, parcel, s.crop, s.disease, s.rawLabel, s.confidence, s.status, when],
  );
  return rows[0].id;
}

beforeAll(async () => {
  owner = await makeUser('landowner');
  viewer = await makeUser('manager');
  stranger = await makeUser('landowner');

  parcelId = (await as(owner).post('/api/v1/parcels',
    { name: 'Treat plot', coordinates: SQUARE })).body.data.parcel.id;
  historyParcelId = (await as(owner).post('/api/v1/parcels',
    { name: 'Parcel B', coordinates: SQUARE })).body.data.parcel.id;
  strangerParcelId = (await as(stranger).post('/api/v1/parcels',
    { name: 'Not yours', coordinates: SQUARE })).body.data.parcel.id;

  await as(owner).post('/api/v1/managers/assignments',
    { parcelId, managerId: viewer.id, permissionLevel: 'view_only' });

  scanId = (await as(owner).post('/api/v1/scan/predict', { ...RUST, parcelId })).body.id;
  strangerScanId = (await as(stranger).post('/api/v1/scan/predict',
    { ...RUST, parcelId: strangerParcelId })).body.id;
});

afterAll(async () => {
  // Deleting the users cascades through scans into the append-only tables —
  // which must still be allowed: removing an account is not editing a record.
  for (const u of [owner, viewer, stranger]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

describe('POST /scan/:id/treatments', () => {
  it('records a treatment, taking the parcel from the scan rather than the request', async () => {
    const res = await as(owner).post(`/api/v1/scan/${scanId}/treatments`, {
      method: 'chemical', product: 'Propiconazole 25 EC', doseText: '200 ml in 100 L', parcelId: strangerParcelId,
    });
    expect(res.status).toBe(201);
    const t = res.body.data.treatment;
    expect(t.parcel_id).toBe(parcelId);
    expect(t.applied_by).toBe(owner.id);
    expect(t.method).toBe('chemical');
    // Server clock, not a client claim.
    expect(Math.abs(new Date(t.applied_at) - Date.now())).toBeLessThan(60 * 1000);
  });

  it('returns 404 for a scan on someone else’s parcel, and writes nothing', async () => {
    const res = await as(owner).post(`/api/v1/scan/${strangerScanId}/treatments`, { method: 'cultural' });
    expect(res.status).toBe(404);
    const { rows } = await pool.query(
      'SELECT count(*)::int AS n FROM scan_treatments WHERE scan_id = $1', [strangerScanId]);
    expect(rows[0].n).toBe(0);
  });

  it('requires the product for a chemical treatment, as a field error', async () => {
    const res = await as(owner).post(`/api/v1/scan/${scanId}/treatments`, { method: 'chemical' });
    expect(res.status).toBe(422);
    expect(res.body.errors.map((e) => e.field)).toContain('product');
  });

  it('refuses a view_only manager, who can scan but not record work on the land', async () => {
    const res = await as(viewer).post(`/api/v1/scan/${scanId}/treatments`, { method: 'cultural' });
    expect(res.status).toBe(403);
  });

  it('refuses a scan with no parcel', async () => {
    const loose = (await as(owner).post('/api/v1/scan/predict', RUST)).body.id;
    const res = await as(owner).post(`/api/v1/scan/${loose}/treatments`, { method: 'cultural' });
    expect(res.status).toBe(422);
  });
});

describe('the treatment record is append-only', () => {
  it('refuses a direct UPDATE or DELETE at the database', async () => {
    const { rows } = await pool.query('SELECT id FROM scan_treatments WHERE scan_id = $1 LIMIT 1', [scanId]);
    await expect(pool.query("UPDATE scan_treatments SET product = 'something else' WHERE id = $1",
      [rows[0].id])).rejects.toThrow(/append-only/);
    await expect(pool.query('DELETE FROM scan_treatments WHERE id = $1', [rows[0].id]))
      .rejects.toThrow(/append-only/);
  });
});

describe('POST /scan/treatments/:id/follow-up', () => {
  let treatmentId;

  beforeAll(async () => {
    treatmentId = (await as(owner).post(`/api/v1/scan/${scanId}/treatments`,
      { method: 'cultural', notes: 'Removed the worst-hit plants' })).body.data.treatment.id;
  });

  it.each([0, 6, 'great'])('rejects an effectiveness of %p as a field error', async (effectiveness) => {
    const res = await as(owner).post(`/api/v1/scan/treatments/${treatmentId}/follow-up`, { effectiveness });
    expect(res.status).toBe(422);
    expect(res.body.errors.map((e) => e.field)).toContain('effectiveness');
  });

  it('lets a view_only manager rate it against a new scan of the same parcel', async () => {
    const later = (await as(viewer).post('/api/v1/scan/predict',
      { ...RUST, parcelId, confidence: 70, status: 'warning' })).body.id;
    const res = await as(viewer).post(`/api/v1/scan/treatments/${treatmentId}/follow-up`,
      { effectiveness: 4, followUpScanId: later });
    expect(res.status).toBe(201);
    expect(res.body.data.followUp.rated_by).toBe(viewer.id);
  });

  it('refuses a follow-up scan from another parcel', async () => {
    const res = await as(owner).post(`/api/v1/scan/treatments/${treatmentId}/follow-up`,
      { effectiveness: 3, followUpScanId: strangerScanId });
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('followUpScanId');
  });

  it('returns 404 to a stranger', async () => {
    const res = await as(stranger).post(`/api/v1/scan/treatments/${treatmentId}/follow-up`, { effectiveness: 3 });
    expect(res.status).toBe(404);
  });

  it('takes an opt-in photo that the parcel’s people can open and a stranger cannot', async () => {
    const up = await request(app).post('/api/v1/attachments')
      .set('Authorization', `Bearer ${owner.token}`)
      .field('kind', 'treatment_photo')
      .attach('file', JPEG, { filename: 'after.jpg', contentType: 'image/jpeg' });
    expect(up.status).toBe(201);
    const photoId = up.body.data.attachment.id;

    const res = await as(owner).post(`/api/v1/scan/treatments/${treatmentId}/follow-up`,
      { effectiveness: 5, photoId });
    expect(res.status).toBe(201);

    expect((await as(viewer).get(`/api/v1/attachments/${photoId}`)).status).toBe(200);
    expect((await as(stranger).get(`/api/v1/attachments/${photoId}`)).status).toBe(404);
  });
});

describe('GET /scan/history', () => {
  it('returns the treatment chain in order, on the parcel record for everyone on it', async () => {
    const res = await as(viewer).get(`/api/v1/scan/history?parcelId=${parcelId}`);
    expect(res.status).toBe(200);
    const scan = res.body.data.scans.find((s) => s.id === scanId);
    expect(scan).toBeTruthy();

    const chain = scan.treatments;
    expect(chain.map((t) => t.method)).toEqual(['chemical', 'cultural']);
    const times = chain.map((t) => new Date(t.applied_at).getTime());
    expect([...times].sort((a, b) => a - b)).toEqual(times);

    const ratings = chain[1].followups.map((f) => f.effectiveness);
    expect(ratings).toEqual([4, 5]);
    expect(chain[1].followups[0].rated_by_name).toBeTruthy();
  });

  it('keeps the personal feed personal, and hides a stranger’s parcel record', async () => {
    const mine = (await as(viewer).get('/api/v1/scan/history')).body.data.scans;
    expect(mine.map((s) => s.id)).not.toContain(scanId);
    expect((await as(stranger).get(`/api/v1/scan/history?parcelId=${parcelId}`)).status).toBe(404);
  });
});

describe('POST /tasks with a scan', () => {
  it('makes a disease task linked to the scan', async () => {
    const res = await as(owner).post('/api/v1/tasks',
      { parcelId, title: 'Treat Wheat Yellow Rust', scanId });
    expect(res.status).toBe(201);
    expect(res.body.data.task.source).toBe('disease');
    expect(res.body.data.task.scan_id).toBe(scanId);

    const t = await as(owner).post(`/api/v1/scan/${scanId}/treatments`,
      { method: 'cultural', taskId: res.body.data.task.id });
    expect(t.status).toBe(201);
    expect(t.body.data.treatment.task_id).toBe(res.body.data.task.id);
  });

  it('refuses a scan from another parcel, and a task not raised from the scan', async () => {
    const bad = await as(owner).post('/api/v1/tasks',
      { parcelId: historyParcelId, title: 'Treat', scanId });
    expect(bad.status).toBe(422);
    expect(bad.body.errors[0].field).toBe('scanId');

    const plain = (await as(owner).post('/api/v1/tasks', { parcelId, title: 'Weed' })).body.data.task;
    const t = await as(owner).post(`/api/v1/scan/${scanId}/treatments`, { method: 'cultural', taskId: plain.id });
    expect(t.status).toBe(422);
    expect(t.body.errors[0].field).toBe('taskId');
  });
});

describe('the re-scan job', () => {
  it('raises one re-scan task for a week-old treatment with no follow-up, however often it runs', async () => {
    const { rows } = await pool.query(
      `INSERT INTO scan_treatments (scan_id, parcel_id, applied_by, method, product, applied_at)
       VALUES ($1,$2,$3,'chemical','Propiconazole', NOW() - INTERVAL '8 days') RETURNING id`,
      [scanId, parcelId, owner.id],
    );
    const old = rows[0].id;

    const first = await scanJobs.requestRescans();
    const second = await scanJobs.requestRescans();
    expect(second.ids).toHaveLength(0);

    const { rows: req } = await pool.query(
      `SELECT r.task_id, t.source, t.scan_id, t.due_at FROM scan_rescan_requests r
       JOIN tasks t ON t.id = r.task_id WHERE r.treatment_id = $1`, [old]);
    expect(req).toHaveLength(1);
    expect(first.ids).toContain(req[0].task_id);
    expect(req[0].source).toBe('disease');
    expect(req[0].scan_id).toBe(scanId);
  });

  it('leaves alone a treatment that already has a follow-up, or is too recent', async () => {
    const { rows } = await pool.query(
      `INSERT INTO scan_treatments (scan_id, parcel_id, applied_by, method, applied_at)
       VALUES ($1,$2,$3,'cultural', NOW() - INTERVAL '9 days'), ($1,$2,$3,'cultural', NOW() - INTERVAL '2 days')
       RETURNING id`,
      [scanId, parcelId, owner.id],
    );
    await pool.query(
      'INSERT INTO scan_followups (treatment_id, effectiveness, rated_by) VALUES ($1, 4, $2)',
      [rows[0].id, owner.id]);

    await scanJobs.requestRescans();
    const { rows: claimed } = await pool.query(
      'SELECT treatment_id FROM scan_rescan_requests WHERE treatment_id = ANY($1::uuid[])',
      [rows.map((r) => r.id)]);
    expect(claimed).toHaveLength(0);
  });
});

describe('seasons', () => {
  it.each([
    ['2025-12-15T08:00:00Z', 'Rabi 2025-26'],
    ['2026-02-10T08:00:00Z', 'Rabi 2025-26'],
    // 20:00 UTC on 31 March is already 1 April in Karachi.
    ['2026-03-31T20:00:00Z', 'Kharif 2026'],
    ['2025-09-30T20:00:00Z', 'Rabi 2025-26'],
    ['2025-07-01T08:00:00Z', 'Kharif 2025'],
  ])('%s falls in %s', (when, label) => {
    expect(scanService.seasonOf(when).label).toBe(label);
  });
});

describe('GET /scan/insights', () => {
  beforeAll(async () => {
    // Rabi 2025-26 seen twice across the new year; Rabi 2024-25 seen once;
    // Rabi 2023-24 looked at but healthy, plus a low-confidence "rust" that must
    // not count as a sighting; a Kharif season looked at and healthy.
    await scanAt(historyParcelId, '2025-12-10T08:00:00Z');
    await scanAt(historyParcelId, '2026-02-12T08:00:00Z');
    await scanAt(historyParcelId, '2025-01-20T08:00:00Z');
    await scanAt(historyParcelId, '2023-12-05T08:00:00Z', { status: 'healthy', disease: 'Wheat Healthy', rawLabel: 'wheat__healthy' });
    await scanAt(historyParcelId, '2024-01-05T08:00:00Z', { confidence: 41 });
    await scanAt(historyParcelId, '2025-07-01T08:00:00Z', { status: 'healthy', disease: 'Rice Healthy', rawLabel: 'rice__healthy', crop: 'rice' });
  });

  it('counts seasons, not scans, and treats December and February as one Rabi', async () => {
    const res = await as(owner).get(`/api/v1/scan/insights?parcelId=${historyParcelId}`);
    expect(res.status).toBe(200);
    const rust = res.body.data.insights.find((i) => i.raw_label === 'wheat__yellow_rust');

    expect(rust.season_type).toBe('Rabi');
    expect(rust.seen_in).toBe(2);
    expect(rust.of_last).toBe(3);
    expect(rust.scan_count).toBe(3);
    expect(rust.seasons.sort()).toEqual(['Rabi 2024-25', 'Rabi 2025-26']);
    expect(rust.recurring).toBe(true);
    expect(rust.summary).toBe('Wheat Yellow Rust seen in 2 of the last 3 Rabi seasons scanned on Parcel B');
  });

  it('is 404 for a parcel the caller cannot reach', async () => {
    expect((await as(stranger).get(`/api/v1/scan/insights?parcelId=${historyParcelId}`)).status).toBe(404);
  });
});

describe('GET /scan/prevention', () => {
  it('returns nothing at all for a parcel with no disease history', async () => {
    const empty = (await as(stranger).post('/api/v1/parcels',
      { name: 'Clean', coordinates: SQUARE })).body.data.parcel.id;
    const res = await as(stranger).get(`/api/v1/scan/prevention?parcelId=${empty}`);
    expect(res.status).toBe(200);
    expect(res.body.data.items).toEqual([]);
  });

  it('gives the disease’s prevention steps, each with the history fact behind it', async () => {
    // The agro service is not running under test: the response must still come
    // back, with the missing rotation advice stated rather than silently absent.
    const res = await as(owner).get(`/api/v1/scan/prevention?parcelId=${historyParcelId}`);
    expect(res.status).toBe(200);
    const items = res.body.data.items.filter((i) => i.kind === 'prevention');
    expect(items.length).toBeGreaterThan(0);
    for (const i of items) {
      expect(i.raw_label).toBe('wheat__yellow_rust');
      expect(i.basis).toMatch(/seen in 2 of the last 3 Rabi seasons/);
      expect(i.source).toMatch(/record PD0542/);
    }
    const rotation = res.body.data.items.some((i) => i.kind === 'rotation');
    const stated = res.body.data.limitations.some((l) => /Rotation advice is missing/.test(l));
    expect(rotation || stated).toBe(true);
  });

  it('adds the rotation rule when the disease recurs, and only then', async () => {
    const asked = [];
    const rules = async (crop) => {
      asked.push(crop);
      return [{ verdict: 'discouraged', reason: 'wheat after wheat raises rust carry-over', source: 'Starter rule' }];
    };
    const recurring = await scanService.prevention(owner.id, { parcelId: historyParcelId }, { rotationRules: rules });
    const rotation = recurring.items.find((i) => i.kind === 'rotation');
    expect(rotation.text).toBe('Avoid planting wheat straight after wheat on this parcel: '
      + 'wheat after wheat raises rust carry-over.');
    expect(rotation.basis).toMatch(/2 of the last 3 Rabi seasons/);

    // The treat plot has rust in one season only: prevention steps, no rotation.
    asked.length = 0;
    const once = await scanService.prevention(owner.id, { parcelId }, { rotationRules: rules });
    expect(once.items.some((i) => i.kind === 'rotation')).toBe(false);
    expect(asked).toEqual([]);
    expect(once.items[0].basis).toMatch(/Wheat Yellow Rust detected on Treat plot on/);
  });
});
