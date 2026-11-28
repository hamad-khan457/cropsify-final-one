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
  // Pakistani calendar days, as the provider and the alert window both count them.
  const d = new Date(`${service.karachiDate(new Date())}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + offset);
  return d.toISOString().slice(0, 10);
};

/**
 * Every poll is limited to this file's parcels. The test database is the dev
 * database, and an unscoped poll writes the stub's weather onto real farms.
 */
const ours = () => ({ parcelIds: [parcelId, noBoundaryParcelId] });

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
    const res = await weatherJobs.pollWeather({ ...ours(),
      provider: stubProvider([day(), day({ forecastDate: dayFromNow(2), maxC: 30 })]),
    });

    expect(res.polled).toBeGreaterThan(0);
    expect(res.failed).toBe(0);

    const { rows } = await pool.query(
      'SELECT COUNT(*)::int c FROM weather_forecasts WHERE parcel_id = $1', [parcelId]);
    expect(rows[0].c).toBe(2);
  });

  it('skips a parcel with no boundary — there is no honest coordinate to ask about', async () => {
    await weatherJobs.pollWeather({ ...ours(), provider: stubProvider([day()]) });
    const { rows } = await pool.query(
      'SELECT COUNT(*)::int c FROM weather_observations WHERE parcel_id = $1',
      [noBoundaryParcelId]);
    expect(rows[0].c).toBe(0);
  });

  it('says plainly that it was skipped when no provider is configured', async () => {
    const res = await weatherJobs.pollWeather({ ...ours(),
      provider: { isConfigured: () => false, fetchForPoint: async () => { throw new Error('x'); } },
    });
    expect(res.polled).toBe(0);
    expect(res.skipped).toMatch(/not configured/);
  });

  it('lets one parcel’s failure stand alone', async () => {
    const failing = {
      isConfigured: () => true,
      fetchForPoint: async () => { throw new Error('provider exploded'); },
    };
    const res = await weatherJobs.pollWeather({ ...ours(), provider: failing });

    expect(res.failed).toBeGreaterThan(0);
    expect(res.errors[0].message).toMatch(/exploded/);
    // Reported, not thrown: the scheduler records the run rather than dying.
    expect(res.polled).toBe(0);
  });

  it('raises an alert once and notifies both landowner and manager', async () => {
    const provider = stubProvider([day({ rainMm: 60, windKmh: 50 })]);

    const first = await weatherJobs.pollWeather({ ...ours(), provider });
    expect(first.alertsRaised).toBeGreaterThan(0);

    for (const u of [owner, manager]) {
      const feed = await as(u).get('/api/v1/notifications?unreadOnly=true');
      expect(feed.body.data.notifications.some((n) => n.type === 'weather_alert')).toBe(true);
    }

    // Polling every 30 minutes must not re-raise the same storm.
    const second = await weatherJobs.pollWeather({ ...ours(), provider });
    expect(second.alertsRaised).toBe(0);

    const { rows } = await pool.query(
      `SELECT COUNT(*)::int c FROM weather_alerts
       WHERE parcel_id = $1 AND event_type = 'heavy_rain'`, [parcelId]);
    expect(rows[0].c).toBe(1);
  });

  it('does not wipe an acknowledgement on the next poll', async () => {
    const provider = stubProvider([day({ maxC: 44 })]);
    await weatherJobs.pollWeather({ ...ours(), provider });

    const alerts = await as(owner).get(`/api/v1/weather/alerts?parcelId=${parcelId}`);
    const alertId = alerts.body.data.alerts[0].id;
    await as(owner).post(`/api/v1/weather/alerts/${alertId}/acknowledge`, {});

    await weatherJobs.pollWeather({ ...ours(), provider });

    const { rows } = await pool.query(
      'SELECT acknowledged_at FROM weather_alerts WHERE id = $1', [alertId]);
    // Re-raising would put the same undismissable card back in front of someone
    // who has already dealt with it.
    expect(rows[0].acknowledged_at).not.toBeNull();
  });
});

describe('GET /weather/parcels/:id', () => {
  it('serves the cache, with the reading’s age', async () => {
    await weatherJobs.pollWeather({ ...ours(), provider: stubProvider([day()]) });

    const res = await as(owner).get(`/api/v1/weather/parcels/${parcelId}`);
    expect(res.status).toBe(200);
    expect(res.body.data.current.temp_c).toBe(23);
    expect(res.body.data.current.stale).toBe(false);
    expect(res.body.data.current.ageMinutes).toBeLessThan(5);
    expect(res.body.data.forecast).toHaveLength(1);
  });

  it('marks an old reading stale rather than passing it off as now', async () => {
    await weatherJobs.pollWeather({ ...ours(), provider: stubProvider([day()]) });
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
    await weatherJobs.pollWeather({ ...ours(), provider: stubProvider([day()]) });
    expect((await as(manager).get(`/api/v1/weather/parcels/${parcelId}`)).status).toBe(200);
    expect((await as(stranger).get(`/api/v1/weather/parcels/${parcelId}`)).status).toBe(404);
  });

  it('returns rated spray windows over the API', async () => {
    await weatherJobs.pollWeather({ ...ours(),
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
    await weatherJobs.pollWeather({ ...ours(), provider: stubProvider([day({ minC: -1 })]) });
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
    // Grouped by Pakistani day; 30 h and 26 h ago fall on one day except in the
    // hours either side of Karachi midnight, so count days rather than assume.
    const days = res.body.data.days;
    expect(days.length).toBeGreaterThanOrEqual(2);
    expect(days.every((d) => d.source === 'observed')).toBe(true);

    // Rain is summed across the day, not averaged — total fall is what matters.
    const total = days.reduce((a, d) => a + d.rainMm, 0);
    expect(total).toBe(3);
    expect(Math.min(...days.map((d) => d.minTempC))).toBe(20);
    expect(Math.max(...days.map((d) => d.maxTempC))).toBe(31);
  });

  it('prefers the archived record of a day over our own half-hourly readings', async () => {
    const yesterday = dayFromNow(-1);
    await pool.query(
      `INSERT INTO weather_observations (parcel_id, observed_at, temp_c, rain_mm, humidity_pct)
       VALUES ($1, ($2::date + TIME '12:00') AT TIME ZONE 'Asia/Karachi', 99, 99, 50)`,
      [parcelId, yesterday]);
    const repo = require('../src/modules/weather/weather.repository');
    await repo.upsertArchivedDay(parcelId, {
      forecastDate: yesterday, minC: 12, maxC: 24, meanC: 18, humidityPct: 60, rainMm: 4.5, et0Mm: 3.1,
    });

    const res = await as(owner).get(`/api/v1/weather/parcels/${parcelId}/history`);
    const day = res.body.data.days.find((d) => d.day === yesterday);
    expect(day).toMatchObject({ source: 'archive', rainMm: 4.5, avgTempC: 18, minTempC: 12 });
    expect(res.body.data.days.filter((d) => d.day === yesterday)).toHaveLength(1);
  });

  it('never reaches back more than two years (FR8.6)', async () => {
    const res = await as(owner).get(
      `/api/v1/weather/parcels/${parcelId}/history?from=2010-01-01`);
    expect(res.status).toBe(200);
    expect(res.body.data.from).toBe(dayFromNow(-service.HISTORY_MAX_DAYS));
    expect(res.body.data.earliest).toBe(dayFromNow(-service.HISTORY_MAX_DAYS));
  });

  it('rejects a range that ends before it starts, naming the field', async () => {
    const res = await as(owner).get(
      `/api/v1/weather/parcels/${parcelId}/history?from=2026-05-01&to=2026-04-01`);
    expect(res.status).toBe(422);
    expect(res.body.errors.map((e) => e.field)).toContain('to');
  });

  it('puts each recorded season beside the weather of its window (FE-3)', async () => {
    // Rabi is named by its harvest year: Rabi of this year began last November.
    const rabiYear = Number(dayFromNow(0).slice(0, 4));
    const [from] = service.SEASON_WINDOWS.rabi(rabiYear);
    if (from > dayFromNow(-1)) return; // not yet reachable on this calendar date

    const repo = require('../src/modules/weather/weather.repository');
    // Two archived days straddling the new year, inside the window.
    for (const [date, rain] of [[`${rabiYear - 1}-12-31`, 7], [`${rabiYear}-01-01`, 5]]) {
      if (date >= dayFromNow(-service.HISTORY_MAX_DAYS) && date < dayFromNow(0)) {
        await repo.upsertArchivedDay(parcelId, {
          forecastDate: date, minC: 4, maxC: 16, meanC: 10, humidityPct: 70, rainMm: rain, et0Mm: 1.2,
        });
      }
    }
    const { rows: [h] } = await pool.query(
      `INSERT INTO crop_history (parcel_id, crop_name, season, year, yield_mds)
       VALUES ($1, 'Wheat', 'rabi', $2, 41) RETURNING id`, [parcelId, rabiYear]);

    const res = await as(owner).get(`/api/v1/weather/parcels/${parcelId}/history`);
    const season = res.body.data.seasons.find((s) => s.cropHistoryId === h.id);
    expect(season).toMatchObject({ cropName: 'Wheat', season: 'rabi', yieldMds: 41,
                                   from: `${rabiYear - 1}-11-01`, to: `${rabiYear}-04-30` });
    expect(season.rainMm).toBe(12);
    // Two recorded days out of a six-month season is a fragment, and it says so.
    expect(season.complete).toBe(false);
    await pool.query('DELETE FROM crop_history WHERE id = $1', [h.id]);
  });
});

describe('this season against the last two', () => {
  const rows = (from, n, rain) => Array.from({ length: n }, (_, i) => ({
    day: service.addDays(from, i), rainMm: rain, avgTempC: 20,
  }));

  it('reports rain as a percentage of the same dates in earlier years', () => {
    const today = '2026-01-11'; // Rabi, which began on 1 Nov 2025
    const data = [
      ...rows('2025-11-01', 71, 1),  // this season so far: 71 mm
      ...rows('2024-11-01', 71, 2),  // a year earlier: 142 mm
      ...rows('2023-11-01', 71, 2),  // two years earlier: 142 mm
    ];
    const s = service.thisSeasonVsNormal(data, today);
    expect(s).toMatchObject({ season: 'rabi', from: '2025-11-01', to: '2026-01-10',
                              rainMm: 71, normalRainMm: 142, rainDiffPct: -50 });
    expect(s.comparedSeasons).toEqual([2024, 2023]);
  });

  it('declines to compare against a year with too few recorded days', () => {
    const s = service.thisSeasonVsNormal(rows('2025-11-01', 71, 1), '2026-01-11');
    expect(s.comparedSeasons).toEqual([]);
    expect(s.rainDiffPct).toBeNull();
  });
});

describe('the Open-Meteo provider', () => {
  const provider = require('../src/modules/weather/weather.provider');
  const fixture = require('./fixtures/open-meteo-forecast.json');

  it('reads current conditions, taking Pakistan time back to the real instant', () => {
    const c = provider.normaliseCurrent(fixture);
    expect(c.tempC).toBe(fixture.current.temperature_2m);
    expect(c.humidityPct).toBe(fixture.current.relative_humidity_2m);
    expect(c.windKmh).toBe(fixture.current.wind_speed_10m);
    // "2026-10-12T15:00" in Karachi (UTC+5) is 10:00 UTC.
    expect(c.observedAt.toISOString()).toBe(
      new Date(Date.parse(`${fixture.current.time}:00Z`) - 5 * 3600 * 1000).toISOString());
    expect(c.condition).toBeTruthy();
    expect(c.raw.source).toBe('open-meteo');
  });

  it('turns the daily block into one row per Pakistani day', () => {
    const days = provider.normaliseForecast(fixture);
    expect(days).toHaveLength(fixture.daily.time.length);
    expect(days[0].forecastDate).toBe(fixture.daily.time[0]);
    expect(days[1].maxC).toBe(fixture.daily.temperature_2m_max[1]);
    expect(days[1].rainMm).toBe(fixture.daily.precipitation_sum[1]);
    expect(days[1].rainProbabilityPct).toBe(fixture.daily.precipitation_probability_max[1]);
  });

  it('names WMO codes in the vocabulary the app keys its icons on', () => {
    expect(provider.describe(0)).toEqual({ condition: 'clear sky', conditionCode: 'Clear' });
    expect(provider.describe(63).conditionCode).toBe('Rain');
    expect(provider.describe(95).conditionCode).toBe('Thunderstorm');
    expect(provider.describe(12345)).toEqual({ condition: null, conditionCode: null });
  });
});

describe('a poll limited to some parcels', () => {
  it('leaves every other parcel alone — the tests share the dev database', async () => {
    const other = await as(owner).post('/api/v1/parcels', {
      name: 'Untouched plot',
      coordinates: SQUARE.map((p) => ({ lat: p.lat + 0.01, lng: p.lng })),
    });
    const otherId = other.body.data.parcel.id;

    await weatherJobs.pollWeather({ ...ours(), provider: stubProvider([day()]) });

    const { rows } = await pool.query(
      'SELECT COUNT(*)::int c FROM weather_observations WHERE parcel_id = $1', [otherId]);
    expect(rows[0].c).toBe(0);
    await pool.query('DELETE FROM parcels WHERE id = $1', [otherId]);
  });
});

describe('opening a parcel fetches afresh when its reading is old', () => {
  it('refreshes a parcel that has never been fetched', async () => {
    const data = await service.forParcel(owner.id, parcelId,
      { provider: stubProvider([day()], { tempC: 31 }) });
    expect(data.current.temp_c).toBe(31);
    expect(data.current.stale).toBe(false);
    expect(data.forecast).toHaveLength(1);
  });

  it('serves the stored reading, labelled stale, when the provider is down', async () => {
    await weatherJobs.pollWeather({ ...ours(), provider: stubProvider([day()]) });
    // Old reading, and fetched long enough ago that the throttle allows a retry.
    await pool.query(
      `UPDATE weather_observations
       SET observed_at = NOW() - INTERVAL '3 hours', fetched_at = NOW() - INTERVAL '3 hours'
       WHERE parcel_id = $1`, [parcelId]);

    const down = { isConfigured: () => true,
                   fetchForPoint: async () => { throw new Error('provider down'); } };
    const data = await service.forParcel(owner.id, parcelId, { provider: down });
    expect(data.current.temp_c).toBe(23);
    expect(data.current.stale).toBe(true);
  });

  it('does not refetch a fresh reading', async () => {
    await weatherJobs.pollWeather({ ...ours(), provider: stubProvider([day()]) });
    const never = { isConfigured: () => true,
                    fetchForPoint: jest.fn(async () => { throw new Error('should not be called'); }) };
    await service.forParcel(owner.id, parcelId, { provider: never });
    expect(never.fetchForPoint).not.toHaveBeenCalled();
  });
});

describe('GET /weather/parcels — the parcel switcher', () => {
  it('lists each visible parcel with its latest reading and open alerts', async () => {
    await weatherJobs.pollWeather({ ...ours(), provider: stubProvider([day({ rainMm: 60 })]) });

    const res = await as(owner).get('/api/v1/weather/parcels');
    expect(res.status).toBe(200);
    const mine = res.body.data.parcels.find((p) => p.parcel_id === parcelId);
    expect(mine.name).toBe('Weather plot');
    expect(mine.temp_c).toBe(23);
    expect(mine.open_alerts).toBeGreaterThan(0);
    // A parcel with no boundary is listed, with no reading rather than a made-up one.
    const unmapped = res.body.data.parcels.find((p) => p.parcel_id === noBoundaryParcelId);
    expect(unmapped.temp_c).toBeNull();
  });

  it('shows a manager their assigned parcel, and a stranger nothing of it', async () => {
    const asManager = (await as(manager).get('/api/v1/weather/parcels')).body.data.parcels;
    expect(asManager.map((p) => p.parcel_id)).toContain(parcelId);
    const asStranger = (await as(stranger).get('/api/v1/weather/parcels')).body.data.parcels;
    expect(asStranger.map((p) => p.parcel_id)).not.toContain(parcelId);
  });
});

// ---------------------------------------------------------------------------
// The crop advisory (FR8.4, FR8.9, FE-5) and its pieces
// ---------------------------------------------------------------------------

const advisory = require('../src/modules/weather/weather.advisory');

/** Wheat as the knowledge base describes it (FAO-56 figures). */
const WHEAT = {
  id: 'wheat', name_en: 'Wheat',
  kc: { initial: 0.4, mid: 1.15, end: 0.3 },
  temperature_c: { base: 4, optimum_min: 15, optimum_max: 25, absolute_min: 3, absolute_max: 35 },
  rooting_depth_m: { min: 1.5, max: 1.8 },
  depletion_fraction_p: 0.55,
};

const BOUNDARIES = [
  { stage: 'initial', startDay: 0, endDay: 20 },
  { stage: 'development', startDay: 20, endDay: 50 },
  { stage: 'mid_season', startDay: 50, endDay: 110 },
  { stage: 'late_season', startDay: 110, endDay: 150 },
];

/** A plan sown `daysAgo` days before `today`, in the shape activePlanContext returns. */
const planSown = (today, daysAgo, extra = {}) => ({
  cropId: 'wheat', cropName: 'Wheat',
  sowingDate: service.addDays(today, -daysAgo),
  harvestDate: service.addDays(today, 150 - daysAgo),
  stageBoundaries: BOUNDARIES, upcoming: [], lastIrrigationDate: null, ...extra,
});

/** Stored days from `from`, one per day, each with the given figures. */
const series = (from, n, fig) => Array.from({ length: n }, (_, i) => ({
  forecastDate: service.addDays(from, i), minC: 12, maxC: 24, humidityPct: 50,
  rainMm: 0, windKmh: 8, rainProbabilityPct: 0, et0Mm: 5, ...fig,
}));

const hoursOf = (winds, pop = 0) => winds.map((w, i) => ({
  hour: 6 + i, windKmh: w, rainProbabilityPct: pop, rainMm: 0,
}));

describe('the crop coefficient follows the FAO-56 curve', () => {
  const plan = { sowingDate: '2026-01-01', harvestDate: '2026-06-01', stageBoundaries: BOUNDARIES };

  it('is flat at establishment, rises through growth, peaks, then falls', () => {
    expect(advisory.kcOn(plan, WHEAT.kc, '2026-01-05')).toBe(0.4);
    // Halfway through development (day 35 of 20–50): halfway from 0.4 to 1.15.
    expect(advisory.kcOn(plan, WHEAT.kc, '2026-02-05')).toBeCloseTo(0.775, 3);
    expect(advisory.kcOn(plan, WHEAT.kc, '2026-03-02')).toBe(1.15);
    // Halfway through ripening (day 130 of 110–150): halfway from 1.15 to 0.3.
    expect(advisory.kcOn(plan, WHEAT.kc, '2026-05-11')).toBeCloseTo(0.725, 3);
  });

  it('has no coefficient before sowing or after harvest', () => {
    expect(advisory.kcOn(plan, WHEAT.kc, '2025-12-20')).toBeNull();
    expect(advisory.kcOn(plan, WHEAT.kc, '2026-06-10')).toBeNull();
  });
});

describe('the water balance behind the irrigation advice', () => {
  const today = '2026-03-15';

  it('says not yet when the root zone still holds plenty', () => {
    // Loam, mid-season wheat, watered 5 days ago: 5 × 5 mm × 1.15 = 28.75 mm used,
    // against 0.55 × 155 mm/m × 1.5 m ≈ 128 mm available.
    const plan = planSown(today, 70, { lastIrrigationDate: service.addDays(today, -5) });
    const wb = advisory.waterBalance({ plan, crop: WHEAT, soilType: 'Loam', today,
                                       days: series(service.addDays(today, -5), 8, {}) });
    expect(wb.decision).toBe('ok');
    expect(wb.cropUseMm).toBe(29);
    expect(wb.readilyAvailableMm).toBe(128);
    expect(wb.sinceSource).toBe('calendar_irrigation');
  });

  it('says irrigate when a sandy root zone is spent, naming the date it assumed', () => {
    // No watering on the calendar: 14 days assumed. 14 × 5 × 1.15 = 80.5 mm used;
    // sand holds 0.55 × 80 × 1.5 = 66 mm.
    const plan = planSown(today, 70);
    const wb = advisory.waterBalance({ plan, crop: WHEAT, soilType: 'Sand', today,
                                       days: series(service.addDays(today, -14), 17, {}) });
    expect(wb.decision).toBe('irrigate');
    expect(wb.sinceSource).toBe('assumed');
    expect(wb.since).toBe(service.addDays(today, -14));
  });

  it('says hold off when enough rain is coming to cover it', () => {
    const plan = planSown(today, 70);
    const days = series(service.addDays(today, -14), 17, {});
    days.find((d) => d.forecastDate === service.addDays(today, 1)).rainMm = 45; // 36 mm effective
    const wb = advisory.waterBalance({ plan, crop: WHEAT, soilType: 'Sand', today, days });
    expect(wb.decision).toBe('delay');
    expect(wb.next3DaysRainMm).toBe(36);
  });

  it('reads the soil type however the app spelled it', () => {
    expect(advisory.soilWaterPerM('sandy-loam')).toEqual({ mmPerM: 130, assumed: false });
    expect(advisory.soilWaterPerM('Sandy loam').mmPerM).toBe(130);
    expect(advisory.soilWaterPerM('clay-loam').mmPerM).toBe(155);
    expect(advisory.soilWaterPerM('Clay').mmPerM).toBe(160);
    expect(advisory.soilWaterPerM('rocky')).toEqual({ mmPerM: 140, assumed: true });
  });

  it('ignores a drizzle that never reaches the roots', () => {
    expect(advisory.effectiveRain(3)).toBe(0);
    expect(advisory.effectiveRain(10)).toBe(8);
  });

  it('cannot balance without a crop record or recorded days', () => {
    const plan = planSown(today, 70);
    expect(advisory.waterBalance({ plan, crop: null, today, days: series(today, 3, {}) })).toBeNull();
    expect(advisory.waterBalance({ plan, crop: WHEAT, today, days: [] })).toBeNull();
  });
});

describe('spray windows by the hour', () => {
  it('finds the calm morning a windy afternoon would hide', () => {
    //            06 07 08 09 10 11  12  13  14 15 16 17
    const hours = hoursOf([4, 5, 6, 8, 9, 12, 18, 20, 15, 9, 8, 7]);
    const w = advisory.bestSprayWindow(hours, service.SPRAY);
    expect(w).toMatchObject({ rating: 'safe', from: '06:00', to: '11:00', hours: 5 });

    // The daily rule, given the day's 20 km/h maximum, would call this day unsafe.
    const day = { forecastDate: '2026-03-15', windKmh: 20, rainMm: 0, rainProbabilityPct: 0 };
    expect(service.rateSprayWindow(day).rating).toBe('unsafe');
    const rated = service.rateSprayWindow({ ...day, hourly: hours });
    expect(rated.rating).toBe('safe');
    expect(rated.bestWindow).toEqual({ from: '06:00', to: '11:00' });
  });

  it('is only cautious about a calm window with rain right behind it', () => {
    const hours = hoursOf([4, 5, 6, 8, 9, 12, 18, 20, 15, 9, 8, 7]);
    hours.find((h) => h.hour === 12).rainProbabilityPct = 85; // an hour after 06:00–11:00 ends
    const w = advisory.bestSprayWindow(hours, service.SPRAY);
    expect(w).toMatchObject({ rating: 'caution', from: '06:00', to: '11:00', rainSoonAfter: true });
    const rated = service.rateSprayWindow({ forecastDate: '2026-03-15', windKmh: 20, rainMm: 6,
                                            rainProbabilityPct: 85, hourly: hours });
    expect(rated.reasons[1]).toMatch(/rainfast/);
  });

  it('needs two hours in a row, and says why a day has none', () => {
    const hours = hoursOf([9, 18, 9, 18, 9, 18, 18, 18, 18, 18, 18, 18]);
    expect(advisory.bestSprayWindow(hours, service.SPRAY)).toBeNull();
    const rated = service.rateSprayWindow({ forecastDate: '2026-03-15', windKmh: 18,
                                            rainMm: 0, rainProbabilityPct: 0, hourly: hours });
    expect(rated.rating).toBe('unsafe');
    expect(rated.reasons[0]).toMatch(/two calm, dry hours/);
  });
});

describe('the advisory', () => {
  const today = '2026-03-15';
  const past = (fig = {}) => series(service.addDays(today, -14), 14, fig);
  const ahead = (fig = {}) => series(today, 7, fig);
  const build = (args) => advisory.buildAdvisories({ today, spray: service.SPRAY, ...args });

  it('warns of heat at the crop’s own limit — well below the 42 °C alert', () => {
    const plan = planSown(today, 70);
    const days = [...past(), ...ahead({ maxC: 36 })];
    const out = build({ plan, crop: WHEAT, soilType: 'Loam', days });
    const heat = out.advisories.find((a) => a.id === 'heat_stress');
    expect(heat.severity).toBe('high');
    expect(heat.basis).toMatch(/35 °C/);
    // No extreme-weather alert fires at 36 °C — only the crop advice speaks.
    expect(service.evaluateAlerts(ahead({ maxC: 36 }), { today: new Date(`${today}T06:00:00Z`) }))
      .toEqual([]);
  });

  it('raises a rust watch on humid, mild days for wheat — as a watch, not a diagnosis', () => {
    const plan = planSown(today, 70);
    const days = [...past(), ...ahead({ humidityPct: 86, minC: 11, maxC: 19, meanC: 15 })];
    const watch = build({ plan, crop: WHEAT, soilType: 'Loam', days })
      .advisories.find((a) => a.id === 'disease_watch');
    expect(watch.title).toMatch(/rust/);
    expect(watch.basis).toMatch(/not a diagnosis/);
  });

  it('moves a planned spray to the next safe window', () => {
    const plan = planSown(today, 70, {
      upcoming: [{ id: 'a1', activity_type: 'pest_control', title: 'Spray for aphids',
                   scheduled_date: today }],
    });
    const days = [...past(), ...ahead()];
    days.find((d) => d.forecastDate === today).hourly = hoursOf(Array(12).fill(20));
    days.find((d) => d.forecastDate === service.addDays(today, 1)).hourly = hoursOf(Array(12).fill(5));
    const spray = build({ plan, crop: WHEAT, soilType: 'Loam', days })
      .advisories.find((a) => a.kind === 'spray');
    expect(spray.severity).toBe('high');
    expect(spray.detail).toMatch(/tomorrow 06:00–18:00/);
  });

  it('always gives three to five, most urgent first', () => {
    const plan = planSown(today, 70);
    const calm = build({ plan, crop: WHEAT, soilType: 'Loam', days: [...past(), ...ahead()] });
    expect(calm.advisories.length).toBeGreaterThanOrEqual(3);
    expect(calm.advisories.length).toBeLessThanOrEqual(5);

    const rough = build({ plan, crop: WHEAT, soilType: 'Sand',
                          days: [...past(), ...ahead({ maxC: 36, humidityPct: 86, meanC: 15 })] });
    const ranks = rough.advisories.map((a) => ({ high: 0, medium: 1, info: 2 }[a.severity]));
    expect(ranks).toEqual([...ranks].sort());
    expect(rough.advisories.length).toBeLessThanOrEqual(5);
  });

  it('says it is general when there is no crop plan, and still helps', () => {
    const out = build({ plan: null, crop: null, days: [...past(), ...ahead({ rainMm: 6 })] });
    expect(out.general).toBe(true);
    expect(out.waterBalance).toBeNull();
    expect(out.advisories.map((a) => a.id)).toContain('no_plan');
    expect(out.advisories.length).toBeGreaterThanOrEqual(3);
  });
});

describe('FE-2: the crop line on an extreme-weather alert', () => {
  const today = '2026-03-15';

  it('speaks to the crop and its stage', () => {
    const line = advisory.protectionFor('heatwave', WHEAT, planSown(today, 70), today);
    expect(line).toMatch(/^Wheat \(flowering and grain fill\)/);
    expect(advisory.protectionFor('heavy_rain', WHEAT, planSown(today, 130), today))
      .toMatch(/near harvest/);
    expect(advisory.protectionFor('high_wind', WHEAT, planSown(today, 70), today))
      .toMatch(/lodge/);
  });

  it('says nothing when there is nothing specific to say', () => {
    expect(advisory.protectionFor('high_wind', WHEAT, planSown(today, 5), today)).toBeNull();
    expect(advisory.protectionFor('heatwave', WHEAT, planSown(today, -10), today)).toBeNull();
  });
});

describe('GET /weather/parcels/:id/advisory', () => {
  /** An active wheat plan on the test parcel, sown 70 days ago. */
  async function seedPlan() {
    const today = service.karachiDate(new Date());
    const { rows: [p] } = await pool.query(
      `INSERT INTO seasonal_plans (parcel_id, crop_id, crop_name, season, sowing_date, harvest_date,
                                   generated_from)
       VALUES ($1, 'wheat', 'Wheat', 'rabi', $2, $3, $4) RETURNING id`,
      [parcelId, service.addDays(today, -70), service.addDays(today, 80),
       JSON.stringify({ stageBoundaries: BOUNDARIES })]);
    // One activity the weather job already moved, and one irrigation due tomorrow.
    await pool.query(
      `INSERT INTO plan_activities (plan_id, activity_type, title, stage, scheduled_date,
                                    original_date, reschedule_reason)
       VALUES ($1, 'fertilisation', 'Top-dress urea', 'mid_season', $2, $3, 'Moved: heavy rain'),
              ($1, 'irrigation', 'Third irrigation', 'mid_season', $4, $4, NULL)`,
      [p.id, service.addDays(today, 2), service.addDays(today, 0), service.addDays(today, 1)]);
  }

  afterEach(async () => {
    await pool.query('DELETE FROM seasonal_plans WHERE parcel_id = $1', [parcelId]);
  });

  it('is general, and says so, without a crop plan', async () => {
    await weatherJobs.pollWeather({ ...ours(), provider: stubProvider([day()]) });
    const res = await as(owner).get(`/api/v1/weather/parcels/${parcelId}/advisory`);
    expect(res.status).toBe(200);
    expect(res.body.data).toMatchObject({ general: true, crop: null, calendarChanges: [] });
  });

  it('reads the crop and stage from the plan and lists what the weather moved', async () => {
    await seedPlan();
    await weatherJobs.pollWeather({ ...ours(), provider: stubProvider([day()]) });

    const data = await service.cropAdvisory(owner.id, parcelId, { cropLoader: async () => WHEAT });
    expect(data).toMatchObject({ general: false, stage: 'mid_season', kc: 1.15,
                                 crop: { id: 'wheat', name: 'Wheat' } });
    expect(data.calendarChanges).toHaveLength(1);
    expect(data.calendarChanges[0]).toMatchObject({ title: 'Top-dress urea',
                                                    reschedule_reason: 'Moved: heavy rain' });
    expect(data.advisories.length).toBeGreaterThanOrEqual(3);
  });

  it('is open to the parcel’s manager and hidden from a stranger', async () => {
    expect((await as(manager).get(`/api/v1/weather/parcels/${parcelId}/advisory`)).status).toBe(200);
    expect((await as(stranger).get(`/api/v1/weather/parcels/${parcelId}/advisory`)).status).toBe(404);
  });

  it('puts the crop line first on an alert raised for a planted parcel (FE-2)', async () => {
    await seedPlan();
    await weatherJobs.pollWeather({
      ...ours(), provider: stubProvider([day({ maxC: 44 })]), cropLoader: async () => WHEAT,
    });
    const { rows: [alert] } = await pool.query(
      "SELECT recommendations FROM weather_alerts WHERE parcel_id = $1 AND event_type = 'heatwave'",
      [parcelId]);
    expect(alert.recommendations[0]).toMatch(/^Wheat \(flowering and grain fill\)/);
    expect(alert.recommendations.length).toBe(4);
  });
});

describe('spray windows over the API, by the hour', () => {
  it('stores the daylight hours and rates the day by its best window', async () => {
    const hours = hoursOf([4, 5, 6, 8, 9, 12, 18, 20, 15, 9, 8, 7]);
    await weatherJobs.pollWeather({
      ...ours(),
      provider: stubProvider([day({ forecastDate: dayFromNow(0), windKmh: 20, hourly: hours })]),
    });
    const res = await as(owner).get(`/api/v1/weather/parcels/${parcelId}/spray-windows`);
    const today = res.body.data.windows.find((w) => w.date === dayFromNow(0));
    expect(today).toMatchObject({ rating: 'safe', bestWindow: { from: '06:00', to: '11:00' } });

    // …and the hourly slots stay out of the main weather response.
    const main = await as(owner).get(`/api/v1/weather/parcels/${parcelId}`);
    expect(main.body.data.forecast[0].hourly).toBeUndefined();
  });
});

describe('the history backfill job (FR8.6)', () => {
  const archive = (days) => ({
    fetchDailyHistory: jest.fn(async (lat, lon, from, to) => days
      .filter((d) => d.forecastDate >= from && d.forecastDate <= to)),
  });
  const archived = (n) => Array.from({ length: n }, (_, i) => ({
    forecastDate: dayFromNow(-(i + 1)), minC: 10, maxC: 22, meanC: 16, humidityPct: 60,
    rainMm: 1, et0Mm: 2.5,
  }));

  it('fills from two years back, then resumes from the newest stored day', async () => {
    const provider = archive(archived(5));
    const first = await weatherJobs.backfillWeatherHistory({ ...ours(), provider });
    // The unmapped parcel has no coordinate and is not polled at all.
    expect(first).toMatchObject({ parcels: 1, fetched: 1, days: 5, failed: 0 });
    expect(provider.fetchDailyHistory.mock.calls[0][2]).toBe(dayFromNow(-service.HISTORY_MAX_DAYS));
    expect(provider.fetchDailyHistory.mock.calls[0][3]).toBe(dayFromNow(-1));

    const second = await weatherJobs.backfillWeatherHistory({ ...ours(), provider });
    expect(second).toMatchObject({ upToDate: 1, fetched: 0 });

    const { rows } = await pool.query(
      `SELECT COUNT(*)::int c FROM weather_forecasts WHERE parcel_id = $1 AND source = 'archive'`,
      [parcelId]);
    expect(rows[0].c).toBe(5);
  });

  it('is never overwritten by the poller re-sending last week', async () => {
    await weatherJobs.backfillWeatherHistory({ ...ours(), provider: archive(archived(1)) });
    await weatherJobs.pollWeather({
      ...ours(), provider: stubProvider([day({ forecastDate: dayFromNow(-1), rainMm: 77 })]),
    });
    const { rows } = await pool.query(
      'SELECT rain_mm, source FROM weather_forecasts WHERE parcel_id = $1 AND forecast_date = $2',
      [parcelId, dayFromNow(-1)]);
    expect(rows[0]).toMatchObject({ source: 'archive' });
    expect(Number(rows[0].rain_mm)).toBe(1);
  });

  it('treats a parcel deleted mid-run as removed, not failed', async () => {
    const gone = { code: '23503', message: 'violates foreign key constraint' };
    const res = await weatherJobs.backfillWeatherHistory({
      ...ours(), provider: { fetchDailyHistory: async () => { throw gone; } },
    });
    expect(res).toMatchObject({ removed: 1, failed: 0 });
  });

  it('reports a failing archive without stopping', async () => {
    const res = await weatherJobs.backfillWeatherHistory({
      ...ours(), provider: { fetchDailyHistory: async () => { throw new Error('archive down'); } },
    });
    expect(res).toMatchObject({ failed: 1 });
    expect(res.errors[0].message).toBe('archive down');
  });
});

describe('the risk agent turns a serious alert into a manager task (M9 FE-6)', () => {
  const now = new Date('2026-11-29T05:00:00Z');                        // 10:00 PKT
  const alert = (severity, forecastDate = '2026-12-01') => ({
    eventType: 'frost', severity, forecastDate, headline: 'Frost on 1 Dec, -1°C',
    detail: 'Forecast: clear sky.', recommendations: ['Irrigate lightly the evening before.'],
  });

  it('builds the task from the alert, due on the morning of the event', () => {
    const t = service.protectionTask(alert('severe'), { parcelName: 'North field', now });
    expect(t.taskTitle).toBe('Protect the crop: Frost on 1 Dec, -1°C (North field)');
    expect(t.taskInstructions).toContain('- Irrigate lightly the evening before.');
    expect(t.priority).toBe('high');
    expect(t.dueAt.toISOString()).toBe('2026-12-01T01:00:00.000Z');    // 06:00 PKT
    expect(service.protectionTask(alert('warning'), { now }).priority).toBe('medium');
  });

  it('sends nobody out for a mild alert, and never sets a due time already past', () => {
    expect(service.protectionTask(alert('watch'), { now })).toBeNull();
    const today = service.protectionTask(alert('severe', '2026-11-29'), { now });
    expect(today.dueAt.getTime()).toBe(now.getTime() + 3 * 3600 * 1000);
  });

  it('a storm on the parcel creates one task for its manager, logged in the Risk Log', async () => {
    await pool.query("DELETE FROM risk_log WHERE parcel_id = $1 AND source = 'weather'", [parcelId]);
    await pool.query("DELETE FROM tasks WHERE parcel_id = $1 AND source = 'weather'", [parcelId]);
    const provider = stubProvider([day({ rainMm: 60, windKmh: 50 })]);

    await weatherJobs.pollWeather({ ...ours(), provider });
    const { rows: tasks } = await pool.query(
      "SELECT id, title, assigned_to, priority FROM tasks WHERE parcel_id = $1 AND source = 'weather'", [parcelId]);
    expect(tasks.length).toBeGreaterThan(0);
    expect(tasks.every((t) => t.assigned_to === manager.id && t.title.startsWith('Protect the crop:'))).toBe(true);

    const { rows: risks } = await pool.query(
      "SELECT task_id, action_taken FROM risk_log WHERE parcel_id = $1 AND source = 'weather' AND task_id IS NOT NULL",
      [parcelId]);
    expect(risks).toHaveLength(tasks.length);
    expect(risks[0].action_taken).toMatch(/protection task assigned to the manager/);

    // The next half-hourly poll raises no second task for the same storm.
    await pool.query('DELETE FROM weather_alerts WHERE parcel_id = $1', [parcelId]);
    await weatherJobs.pollWeather({ ...ours(), provider });
    const { rows: again } = await pool.query(
      "SELECT COUNT(*)::int c FROM tasks WHERE parcel_id = $1 AND source = 'weather'", [parcelId]);
    expect(again[0].c).toBe(tasks.length);
  });
});
