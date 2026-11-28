/**
 * The end of a season (FR2.14, M2 FE-4): the crop goes into the parcel's history
 * and the next crop is suggested unasked, from the same pipeline the landowner
 * runs, so the rotation rules see what was just harvested. Nothing is accepted
 * until the landowner says so.
 *
 * A stub HTTP server stands in for the agro service (see plan-handoff.test.js);
 * it records every request and can be switched off to test the retry.
 */
const http = require('http');
const request = require('supertest');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

let app; let stub; let rotationJobs;
let owner; let stranger; let parcelId; let otherParcelId;
let agroUp = true;
const sent = [];

const SQUARE = [
  { lat: 31.4190, lng: 73.0790 }, { lat: 31.4190, lng: 73.0810 },
  { lat: 31.4210, lng: 73.0810 }, { lat: 31.4210, lng: 73.0790 },
];

/** A Kharif suggestion: the agro service would rank these after a Rabi wheat. */
const RESULT = {
  resolution: { district: 'Faisalabad', province: 'Punjab', method: 'district name' },
  recommendations: [
    { rank: 1, crop_id: 'mungbean', crop_name: 'Mungbean', season: 'kharif', match_percent: 84,
      reasons: ['rotation: Wheat was grown last season - a legume restores nitrogen after a cereal'] },
    { rank: 2, crop_id: 'cotton', crop_name: 'Cotton', season: 'kharif', match_percent: 80 },
    { rank: 3, crop_id: 'maize', crop_name: 'Maize', season: 'kharif', match_percent: 77 },
  ],
  warnings: [],
  pipeline: { yield_model: { id: 1 } },
};

const iso = (d) => d.toISOString().slice(0, 10);
const daysFromNow = (n) => {
  const d = new Date();
  d.setUTCDate(d.getUTCDate() + n);
  return iso(d);
};

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} rotation`, `rot-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, role: u.role, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:  (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

/** A running wheat season on `parcel`, harvest `harvestIn` days from today. */
async function season(parcel, harvestIn) {
  const { rows: [p] } = await pool.query(
    `INSERT INTO seasonal_plans (parcel_id, crop_id, crop_name, season, sowing_date, harvest_date,
                                 status, activated_at)
     VALUES ($1, 'wheat', 'Wheat', 'rabi', $2, $3, 'active', NOW()) RETURNING id`,
    [parcel, daysFromNow(harvestIn - 150), daysFromNow(harvestIn)]);
  await pool.query("UPDATE parcels SET active_crop = 'Wheat' WHERE id = $1", [parcel]);
  return p.id;
}

const suggestionsFor = async (planId) => (await pool.query(
  `SELECT id, trigger, accepted_crop_id FROM crop_recommendations WHERE source_plan_id = $1`,
  [planId])).rows;

const notificationsOf = async (type) => (await pool.query(
  'SELECT title, body, entity_type, entity_id FROM notifications WHERE user_id = $1 AND type = $2',
  [owner.id, type])).rows;

const run = () => rotationJobs.closeFinishedSeasons({ parcelIds: [parcelId, otherParcelId] });

beforeAll(async () => {
  stub = http.createServer((req, res) => {
    let body = '';
    req.on('data', (c) => { body += c; });
    req.on('end', () => {
      if (!agroUp) {
        res.writeHead(503, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ detail: 'down for the test' }));
        return;
      }
      if (req.url.includes('/recommend')) sent.push(JSON.parse(body || '{}'));
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(req.url.startsWith('/api/v1/crops/') ? {} : RESULT));
    });
  });
  await new Promise((resolve) => stub.listen(0, '127.0.0.1', resolve));
  // agro.client reads these when it is first required, so before the app is.
  process.env.AGRO_SERVICE_URL = `http://127.0.0.1:${stub.address().port}`;
  process.env.AGRO_RECOMMEND_TOKEN = 'recommend-token';
  app = require('../src/app');
  rotationJobs = require('../src/jobs/rotation.jobs');

  [owner, stranger] = await Promise.all(['landowner', 'landowner'].map(makeUser));
  const make = async (name) => (await as(owner).post('/api/v1/parcels',
    { name, location: 'Faisalabad, Punjab', coordinates: SQUARE })).body.data.parcel.id;
  parcelId = await make('Rotation plot');
  otherParcelId = await make('Second rotation plot');
});

afterAll(async () => {
  for (const u of [owner, stranger]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await new Promise((resolve) => stub.close(resolve));
  await pool.end();
});

afterEach(async () => {
  agroUp = true;
  sent.length = 0;
  for (const id of [parcelId, otherParcelId]) {
    await pool.query('DELETE FROM crop_recommendations WHERE parcel_id = $1', [id]);
    await pool.query('DELETE FROM seasonal_plans WHERE parcel_id = $1', [id]);
    await pool.query('DELETE FROM crop_history WHERE parcel_id = $1', [id]);
  }
  await pool.query('DELETE FROM notifications WHERE user_id = $1', [owner.id]);
});

describe('the landowner completes a season', () => {
  it('records the crop, suggests the next one from it, and tells the landowner', async () => {
    const planId = await season(parcelId, -2);
    const res = await as(owner).post(`/api/v1/plans/${planId}/complete`, {});
    expect(res.status).toBe(200);

    // The harvested crop is history now — and the first thing the pipeline was told.
    const { rows: history } = await pool.query(
      'SELECT crop_name, season, year FROM crop_history WHERE parcel_id = $1', [parcelId]);
    expect(history).toEqual([{ crop_name: 'Wheat', season: 'rabi',
                               year: Number(daysFromNow(-2).slice(0, 4)) }]);
    expect(sent).toHaveLength(1);
    expect(sent[0].previous_crops[0]).toBe('Wheat');
    const { rows: [parcel] } = await pool.query('SELECT active_crop FROM parcels WHERE id = $1', [parcelId]);
    expect(parcel.active_crop).toBeNull();

    const [suggestion] = await suggestionsFor(planId);
    expect(suggestion).toMatchObject({ trigger: 'season_end', accepted_crop_id: null });
    const [note] = await notificationsOf('crop_suggestion');
    expect(note).toMatchObject({ entity_type: 'crop_recommendation', entity_id: suggestion.id });
    expect(note.body).toMatch(/Wheat is done\. Suggested next: Mungbean, Cotton or Maize/);
  });

  it('starts nothing on its own: no new season until the landowner accepts', async () => {
    const planId = await season(parcelId, -2);
    await as(owner).post(`/api/v1/plans/${planId}/complete`, {});
    const { rows } = await pool.query(
      "SELECT id FROM seasonal_plans WHERE parcel_id = $1 AND status <> 'completed'", [parcelId]);
    expect(rows).toEqual([]);

    // Accepting it is the ordinary accept, and that is what starts the next season.
    const [suggestion] = await suggestionsFor(planId);
    const accepted = await as(owner).post(`/api/v1/recommendations/${suggestion.id}/accept`,
      { cropId: 'mungbean' });
    expect(accepted.status).toBe(200);
    expect(accepted.body.data.recommendation).toMatchObject({ trigger: 'season_end',
                                                              acceptedCropId: 'mungbean' });
  });

  it('lists the suggestion as the system’s, not the landowner’s', async () => {
    const planId = await season(parcelId, -2);
    await as(owner).post(`/api/v1/plans/${planId}/complete`, {});
    const res = await as(owner).get(`/api/v1/recommendations?parcelId=${parcelId}`);
    expect(res.status).toBe(200);
    const listed = JSON.stringify(res.body.data);
    expect(listed).toMatch(/"trigger":"season_end"/);
    expect(listed).toContain(planId);
  });

  it('still closes the season when the agro service is down', async () => {
    agroUp = false;
    const planId = await season(parcelId, -2);
    const res = await as(owner).post(`/api/v1/plans/${planId}/complete`, {});
    expect(res.status).toBe(200);
    expect(res.body.data.plan?.status ?? res.body.data.status).toBe('completed');
    expect(await suggestionsFor(planId)).toEqual([]);
  });

  it('is the landowner’s to close, not a stranger’s', async () => {
    const planId = await season(parcelId, -2);
    expect((await as(stranger).post(`/api/v1/plans/${planId}/complete`, {})).status).toBe(404);
    expect(await suggestionsFor(planId)).toEqual([]);
  });
});

describe('the rotation job', () => {
  it('closes a season two weeks past its harvest date, and leaves a recent one open', async () => {
    const overdue = await season(parcelId, -15);
    const recent = await season(otherParcelId, -5);
    const out = await run();
    expect(out).toMatchObject({ closed: 1 });

    const status = async (id) => (await pool.query(
      'SELECT status, close_reason FROM seasonal_plans WHERE id = $1', [id])).rows[0];
    expect(await status(overdue)).toMatchObject({ status: 'completed' });
    expect((await status(overdue)).close_reason).toMatch(/^Closed automatically/);
    expect(await status(recent)).toMatchObject({ status: 'active', close_reason: null });
    expect(await suggestionsFor(overdue)).toHaveLength(1);
  });

  it('closes a season as soon as its harvest is marked done', async () => {
    const planId = await season(parcelId, 3);
    await pool.query(
      `INSERT INTO plan_activities (plan_id, activity_type, title, scheduled_date, original_date, status)
       VALUES ($1, 'harvest', 'Harvest', $2, $2, 'done')`, [planId, daysFromNow(-1)]);
    expect(await run()).toMatchObject({ closed: 1 });
    expect(await suggestionsFor(planId)).toHaveLength(1);
  });

  it('retries a suggestion that failed, once, and never twice for one season', async () => {
    agroUp = false;
    const planId = await season(parcelId, -15);
    expect(await run()).toMatchObject({ closed: 1, retried: 0 });
    expect(await suggestionsFor(planId)).toEqual([]);

    agroUp = true;
    expect(await run()).toMatchObject({ closed: 0, retried: 1 });
    expect(await run()).toMatchObject({ closed: 0, retried: 0 });
    expect(await suggestionsFor(planId)).toHaveLength(1);
    expect(await notificationsOf('crop_suggestion')).toHaveLength(1);
  });

  it('stops retrying once the parcel has a new season', async () => {
    agroUp = false;
    await season(parcelId, -15);
    await run();
    agroUp = true;
    await season(parcelId, 120);
    expect(await run()).toMatchObject({ retried: 0 });
    expect(sent).toHaveLength(0);
  });
});
