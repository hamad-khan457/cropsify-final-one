/**
 * Weather: polling, alert thresholds, spray windows and honest staleness.
 *
 * The provider is stubbed throughout — these tests never touch the network. That
 * is the whole reason weather.provider is a parameter to the job rather than an
 * import inside it: a test suite that depends on a third party is a test suite
 * that fails for reasons that have nothing to do with the code.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const service = require('../src/modules/weather/weather.service');
const weatherJobs = require('../src/jobs/weather.jobs');

let owner; let manager; let stranger;
let parcelId; let noBoundaryParcelId;

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} wx`, `wx-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, role: u.role, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:  (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

/** ISO date, `offset` days from today. Alerts are relative to now, so tests must be too. */
const dayFromNow = (offset) => {
  const d = new Date();
  d.setUTCDate(d.getUTCDate() + offset);
  return d.toISOString().slice(0, 10);
};

/** A stub provider returning exactly the days it is given. */
const stubProvider = (forecast, current = {}) => ({
  isConfigured: () => true,
  fetchForPoint: async () => ({
    current: {
      observedAt: new Date(), tempC: 23, feelsLikeC: 21, humidityPct: 58,
      windKmh: 14, windDeg: 180, uvIndex: 4, rainMm: 0,
      condition: 'partly cloudy', conditionCode: 'Clouds', raw: { stub: true }, ...current,
    },
    forecast,
  }),
});

const day = (overrides = {}) => ({
  forecastDate: dayFromNow(1), minC: 14, maxC: 27, humidityPct: 50,
  windKmh: 8, rainMm: 0, rainProbabilityPct: 10,
  condition: 'clear sky', conditionCode: 'Clear', raw: {}, ...overrides,
});

beforeAll(async () => {
  await pool.query('SELECT postgis_version()');
  owner = await makeUser('landowner');
  stranger = await makeUser('landowner');
  manager = await makeUser('manager');

  const p = await as(owner).post('/api/v1/parcels', { name: 'Weather plot', coordinates: SQUARE });
  parcelId = p.body.data.parcel.id;

  const np = await as(owner).post('/api/v1/parcels', { name: 'Unmapped plot' });
  noBoundaryParcelId = np.body.data.parcel.id;

  await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
});

afterAll(async () => {
  for (const u of [owner, stranger, manager]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

beforeEach(async () => {
  await pool.query('DELETE FROM weather_alerts WHERE parcel_id = ANY($1)',
                   [[parcelId, noBoundaryParcelId]]);
  await pool.query('DELETE FROM weather_forecasts WHERE parcel_id = ANY($1)',
                   [[parcelId, noBoundaryParcelId]]);
  await pool.query('DELETE FROM weather_observations WHERE parcel_id = ANY($1)',
                   [[parcelId, noBoundaryParcelId]]);
});

describe('alert thresholds', () => {
  // Pure function, no database: the thresholds are the part most likely to be
  // wrong, and they deserve to be readable on their own.
  const evaluate = (overrides) => service.evaluateAlerts([day(overrides)]);
  const types = (alerts) => alerts.map((a) => a.eventType).sort();

  it('raises nothing on an ordinary day', () => {
    expect(evaluate({})).toHaveLength(0);
  });

  it('fires heavy rain at ER29’s 50 mm, and watches from 25', () => {
    expect(evaluate({ rainMm: 24 })).toHaveLength(0);
    expect(evaluate({ rainMm: 25 })[0]).toMatchObject({ eventType: 'heavy_rain', severity: 'watch' });
    expect(evaluate({ rainMm: 50 })[0]).toMatchObject({ eventType: 'heavy_rain', severity: 'severe' });
  });

  it('fires heat at ER29’s 42 °C', () => {
    expect(evaluate({ maxC: 41.9 })).toHaveLength(0);
    expect(evaluate({ maxC: 42 })[0]).toMatchObject({ eventType: 'heatwave', severity: 'warning' });
    expect(evaluate({ maxC: 45 })[0].severity).toBe('severe');
  });

  it('fires frost above zero, where the damage actually starts', () => {
    expect(evaluate({ minC: 5 })).toHaveLength(0);
    expect(evaluate({ minC: 4 })[0]).toMatchObject({ eventType: 'frost', severity: 'warning' });
    expect(evaluate({ minC: 0 })[0].severity).toBe('severe');
  });

  it('raises a storm alongside its parts, not instead of them', () => {
    const alerts = evaluate({ rainMm: 30, windKmh: 45 });
    expect(types(alerts)).toEqual(['heavy_rain', 'high_wind', 'storm']);
  });

  it('carries crop-specific actions, not just a headline', () => {
    const [alert] = evaluate({ maxC: 44 });
    expect(alert.headline).toMatch(/Extreme heat/);
    expect(alert.recommendations.length).toBeGreaterThan(0);
    expect(alert.recommendations.join(' ')).toMatch(/irrigate/i);
  });

  it('only looks at the next 48 hours', () => {
    // ER29 is about what is coming. A storm next week is not actionable today,
    // and yesterday's is not news.
    const soon = service.evaluateAlerts([day({ forecastDate: dayFromNow(1), rainMm: 60 })]);
    const far = service.evaluateAlerts([day({ forecastDate: dayFromNow(6), rainMm: 60 })]);
    const past = service.evaluateAlerts([day({ forecastDate: dayFromNow(-1), rainMm: 60 })]);

    expect(soon).toHaveLength(1);
    expect(far).toHaveLength(0);
    expect(past).toHaveLength(0);
  });
});

describe('spray windows', () => {
  const rate = (overrides) => service.rateSprayWindow(day(overrides));

  it('calls a calm dry day safe, and says why', () => {
    const w = rate({ windKmh: 6, rainProbabilityPct: 5 });
    expect(w.rating).toBe('safe');
    expect(w.reasons[0]).toMatch(/rain unlikely/i);
  });

  it('turns cautious above 10 km/h', () => {
    expect(rate({ windKmh: 12 }).rating).toBe('caution');
  });

  it('refuses above 15 km/h — spray drifts', () => {
    const w = rate({ windKmh: 20 });
    expect(w.rating).toBe('unsafe');
    expect(w.reasons.join(' ')).toMatch(/drift/i);
  });

  it('refuses when rain will wash it off', () => {
    expect(rate({ rainMm: 3 }).rating).toBe('unsafe');
    expect(rate({ rainProbabilityPct: 70 }).rating).toBe('unsafe');
    expect(rate({ rainProbabilityPct: 35 }).rating).toBe('caution');
  });

  it('always explains itself — an unexplained "unsafe" gets ignored', () => {
    for (const w of [rate({ windKmh: 20 }), rate({ rainMm: 5 }), rate({ windKmh: 12 })]) {
      expect(w.reasons.length).toBeGreaterThan(0);
    }
  });
});

describe('the polling job', () => {
  it('stores readings and forecasts for every mapped parcel', async () => {
    const res = await weatherJobs.pollWeather({
      provider: stubProvider([day(), day({ forecastDate: dayFromNow(2), maxC: 30 })]),
    });

    expect(res.polled).toBeGreaterThan(0);
    expect(res.failed).toBe(0);

    const { rows } = await pool.query(
      'SELECT COUNT(*)::int c FROM weather_forecasts WHERE parcel_id = $1', [parcelId]);
    expect(rows[0].c).toBe(2);
  });

  it('skips a parcel with no boundary — there is no honest coordinate to ask about', async () => {
    await weatherJobs.pollWeather({ provider: stubProvider([day()]) });
    const { rows } = await pool.query(
      'SELECT COUNT(*)::int c FROM weather_observations WHERE parcel_id = $1',
      [noBoundaryParcelId]);
    expect(rows[0].c).toBe(0);
  });

  it('says plainly that it was skipped when no API key is set', async () => {
    const res = await weatherJobs.pollWeather({
      provider: { isConfigured: () => false, fetchForPoint: async () => { throw new Error('x'); } },
    });
    expect(res.polled).toBe(0);
    expect(res.skipped).toMatch(/OPENWEATHER_API_KEY/);
  });

  it('lets one parcel’s failure stand alone', async () => {
    const failing = {
      isConfigured: () => true,
      fetchForPoint: async () => { throw new Error('provider exploded'); },
    };
    const res = await weatherJobs.pollWeather({ provider: failing });

    expect(res.failed).toBeGreaterThan(0);
    expect(res.errors[0].message).toMatch(/exploded/);
    // Reported, not thrown: the scheduler records the run rather than dying.
    expect(res.polled).toBe(0);
  });

  it('raises an alert once and notifies both landowner and manager', async () => {
    const provider = stubProvider([day({ rainMm: 60, windKmh: 50 })]);

    const first = await weatherJobs.pollWeather({ provider });
    expect(first.alertsRaised).toBeGreaterThan(0);

    for (const u of [owner, manager]) {
      const feed = await as(u).get('/api/v1/notifications?unreadOnly=true');
      expect(feed.body.data.notifications.some((n) => n.type === 'weather_alert')).toBe(true);
    }

    // Polling every 30 minutes must not re-raise the same storm.
    const second = await weatherJobs.pollWeather({ provider });
    expect(second.alertsRaised).toBe(0);

    const { rows } = await pool.query(
      `SELECT COUNT(*)::int c FROM weather_alerts
       WHERE parcel_id = $1 AND event_type = 'heavy_rain'`, [parcelId]);
    expect(rows[0].c).toBe(1);
  });

  it('does not wipe an acknowledgement on the next poll', async () => {
    const provider = stubProvider([day({ maxC: 44 })]);
    await weatherJobs.pollWeather({ provider });

    const alerts = await as(owner).get(`/api/v1/weather/alerts?parcelId=${parcelId}`);
    const alertId = alerts.body.data.alerts[0].id;
    await as(owner).post(`/api/v1/weather/alerts/${alertId}/acknowledge`, {});

    await weatherJobs.pollWeather({ provider });

    const { rows } = await pool.query(
      'SELECT acknowledged_at FROM weather_alerts WHERE id = $1', [alertId]);
    // Re-raising would put the same undismissable card back in front of someone
    // who has already dealt with it.
    expect(rows[0].acknowledged_at).not.toBeNull();
  });
});

describe('GET /weather/parcels/:id', () => {
  it('serves the cache, with the reading’s age', async () => {
    await weatherJobs.pollWeather({ provider: stubProvider([day()]) });

    const res = await as(owner).get(`/api/v1/weather/parcels/${parcelId}`);
    expect(res.status).toBe(200);
    expect(res.body.data.current.temp_c).toBe(23);
    expect(res.body.data.current.stale).toBe(false);
    expect(res.body.data.current.ageMinutes).toBeLessThan(5);
    expect(res.body.data.forecast).toHaveLength(1);
  });

  it('marks an old reading stale rather than passing it off as now', async () => {
    await weatherJobs.pollWeather({ provider: stubProvider([day()]) });
    await pool.query(
      `UPDATE weather_observations SET observed_at = NOW() - INTERVAL '4 hours'
       WHERE parcel_id = $1`, [parcelId]);

    const res = await as(owner).get(`/api/v1/weather/parcels/${parcelId}`);
    expect(res.body.data.current.stale).toBe(true);
    expect(res.body.data.current.ageMinutes).toBeGreaterThan(service.STALE_AFTER_MINUTES);
  });

  it('says there is no data rather than showing an empty chart', async () => {
    const res = await as(owner).get(`/api/v1/weather/parcels/${parcelId}`);
    expect(res.status).toBe(200);
    expect(res.body.data.hasData).toBe(false);
    expect(res.body.data.current).toBeNull();
    expect(res.body.message).toMatch(/no weather data/i);
  });

  it('is visible to an assigned manager and hidden from a stranger', async () => {
    await weatherJobs.pollWeather({ provider: stubProvider([day()]) });
    expect((await as(manager).get(`/api/v1/weather/parcels/${parcelId}`)).status).toBe(200);
    expect((await as(stranger).get(`/api/v1/weather/parcels/${parcelId}`)).status).toBe(404);
  });

  it('returns rated spray windows over the API', async () => {
    await weatherJobs.pollWeather({
      provider: stubProvider([day({ windKmh: 25 }), day({ forecastDate: dayFromNow(2) })]),
    });
    const res = await as(manager).get(`/api/v1/weather/parcels/${parcelId}/spray-windows`);
    expect(res.status).toBe(200);
    expect(res.body.data.windows[0].rating).toBe('unsafe');
    expect(res.body.data.windows[1].rating).toBe('safe');
  });

  it('rejects a malformed parcel id with 422 rather than a database error', async () => {
    expect((await as(owner).get('/api/v1/weather/parcels/not-a-uuid')).status).toBe(422);
  });

  it('requires a token', async () => {
    expect((await request(app).get(`/api/v1/weather/parcels/${parcelId}`)).status).toBe(401);
  });
});

describe('alerts over the API', () => {
  beforeEach(async () => {
    await weatherJobs.pollWeather({ provider: stubProvider([day({ minC: -1 })]) });
  });

  it('lists what is outstanding and drops it once acknowledged', async () => {
    const before = await as(owner).get(`/api/v1/weather/alerts?parcelId=${parcelId}`);
    expect(before.body.data.alerts).toHaveLength(1);
    expect(before.body.data.alerts[0].event_type).toBe('frost');
    expect(before.body.data.alerts[0].recommendations.length).toBeGreaterThan(0);

    const ack = await as(manager).post(
      `/api/v1/weather/alerts/${before.body.data.alerts[0].id}/acknowledge`, {});
    expect(ack.status).toBe(200);
    expect(ack.body.data.alert.acknowledged_by).toBe(manager.id);

    // FR8.8: the card stays up until somebody says they have seen it.
    expect((await as(owner).get(`/api/v1/weather/alerts?parcelId=${parcelId}`))
      .body.data.alerts).toHaveLength(0);
    expect((await as(owner).get(
      `/api/v1/weather/alerts?parcelId=${parcelId}&includeAcknowledged=true`))
      .body.data.alerts).toHaveLength(1);
  });

  it('keeps the first acknowledgement rather than overwriting it', async () => {
    const list = await as(owner).get(`/api/v1/weather/alerts?parcelId=${parcelId}`);
    const alertId = list.body.data.alerts[0].id;

    await as(manager).post(`/api/v1/weather/alerts/${alertId}/acknowledge`, {});
    const second = await as(owner).post(`/api/v1/weather/alerts/${alertId}/acknowledge`, {});

    expect(second.status).toBe(200);
    expect(second.body.data.alert.acknowledged_by).toBe(manager.id);
  });

  it('shows a stranger nothing', async () => {
    expect((await as(stranger).get('/api/v1/weather/alerts')).body.data.alerts).toHaveLength(0);
    expect((await as(stranger).get(`/api/v1/weather/alerts?parcelId=${parcelId}`)).status).toBe(404);
  });
});

describe('history', () => {
  it('aggregates readings into one row per day', async () => {
    for (const [hoursAgo, temp, rain] of [[30, 20, 2], [26, 24, 1], [4, 31, 0]]) {
      await pool.query(
        `INSERT INTO weather_observations (parcel_id, observed_at, temp_c, rain_mm, humidity_pct)
         VALUES ($1, NOW() - ($2 || ' hours')::interval, $3, $4, 50)`,
        [parcelId, String(hoursAgo), temp, rain]);
    }

    const res = await as(owner).get(`/api/v1/weather/parcels/${parcelId}/history`);
    expect(res.status).toBe(200);
    expect(res.body.data.days.length).toBe(2);

    // Rain is summed across the day, not averaged — total fall is what matters.
    const yesterday = res.body.data.days[1];
    expect(Number(yesterday.rain_mm)).toBe(3);
    expect(Number(yesterday.min_temp_c)).toBe(20);
    expect(Number(yesterday.max_temp_c)).toBe(24);
  });
});
