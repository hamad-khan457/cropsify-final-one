/**
 * The only place that talks to a weather provider.
 *
 * Everything else in this module reads the database, so swapping the source — or
 * stubbing it in tests — touches this file alone. The job and the service accept
 * a provider argument for exactly that reason.
 *
 * The source is Open-Meteo (https://open-meteo.com): no API key, a blend of
 * national weather models, and daily figures computed in Pakistan time — so a
 * "day" here is a Pakistani calendar day, not a UTC one that ends at 5 am.
 * Free for non-commercial use. WEATHER_API_BASE overrides the endpoint (a
 * self-hosted instance, or a stand-in).
 *
 * LI-7 is honest about forecasts being approximate for a specific field. What
 * this module must never do is turn "we do not know" into a confident wrong
 * answer, so a failure here surfaces as an error the caller can report, and the
 * API falls back to the last stored reading *with its age attached*.
 */
const DEFAULT_BASE = 'https://api.open-meteo.com/v1/forecast';
const DEFAULT_ARCHIVE_BASE = 'https://archive-api.open-meteo.com/v1/archive';
const TIMEZONE = 'Asia/Karachi';
// Seven days, not the fourteen the provider offers: forecast skill falls away in
// the second week, and a confident day-12 rain figure is false precision (FE-1's
// "7 to 14 days" is met at seven).
const FORECAST_DAYS = 7;
// What actually fell last week — the advisory's water balance needs it, and the
// archive runs a few days behind.
const PAST_DAYS = 7;

/** Daylight hours kept per day for spray timing: 06:00 to 18:00 local. */
const FIRST_SPRAY_HOUR = 6;
const LAST_SPRAY_HOUR = 17;

/** Kept for callers converting a provider's m/s; Open-Meteo is asked for km/h directly. */
const MS_TO_KMH = 3.6;

const CURRENT_FIELDS = [
  'temperature_2m', 'apparent_temperature', 'relative_humidity_2m', 'precipitation',
  'weather_code', 'wind_speed_10m', 'wind_direction_10m', 'uv_index',
];
const DAILY_FIELDS = [
  'weather_code', 'temperature_2m_max', 'temperature_2m_min', 'temperature_2m_mean',
  'precipitation_sum', 'precipitation_probability_max', 'wind_speed_10m_max',
  'relative_humidity_2m_mean', 'uv_index_max', 'et0_fao_evapotranspiration',
];
const HOURLY_FIELDS = ['wind_speed_10m', 'precipitation_probability', 'precipitation'];
const ARCHIVE_DAILY_FIELDS = [
  'temperature_2m_max', 'temperature_2m_min', 'temperature_2m_mean', 'precipitation_sum',
  'relative_humidity_2m_mean', 'et0_fao_evapotranspiration',
];

/**
 * WMO weather interpretation codes → a description, and the coarse condition
 * code the app's icons key on (the same vocabulary the stored rows already use).
 */
const WMO = {
  0: ['clear sky', 'Clear'],
  1: ['mainly clear', 'Clear'],
  2: ['partly cloudy', 'Clouds'],
  3: ['overcast', 'Clouds'],
  45: ['fog', 'Fog'],
  48: ['freezing fog', 'Fog'],
  51: ['light drizzle', 'Drizzle'],
  53: ['drizzle', 'Drizzle'],
  55: ['dense drizzle', 'Drizzle'],
  56: ['freezing drizzle', 'Drizzle'],
  57: ['dense freezing drizzle', 'Drizzle'],
  61: ['light rain', 'Rain'],
  63: ['rain', 'Rain'],
  65: ['heavy rain', 'Rain'],
  66: ['freezing rain', 'Rain'],
  67: ['heavy freezing rain', 'Rain'],
  71: ['light snow', 'Snow'],
  73: ['snow', 'Snow'],
  75: ['heavy snow', 'Snow'],
  77: ['snow grains', 'Snow'],
  80: ['light rain showers', 'Rain'],
  81: ['rain showers', 'Rain'],
  82: ['violent rain showers', 'Rain'],
  85: ['snow showers', 'Snow'],
  86: ['heavy snow showers', 'Snow'],
  95: ['thunderstorm', 'Thunderstorm'],
  96: ['thunderstorm with hail', 'Thunderstorm'],
  99: ['thunderstorm with heavy hail', 'Thunderstorm'],
};

/** A WMO code as { condition, conditionCode }; nulls for a code we do not know. */
function describe(code) {
  const entry = WMO[code];
  return entry
    ? { condition: entry[0], conditionCode: entry[1] }
    : { condition: null, conditionCode: null };
}

class WeatherProviderError extends Error {
  constructor(message, { status } = {}) {
    super(message);
    this.name = 'WeatherProviderError';
    this.status = status;
  }
}

/** No key to configure: the provider is always available. Kept for the job's contract. */
function isConfigured() {
  return true;
}

async function getJson(url, timeoutMs = 8000) {
  // A hung provider must not hold a job — or a screen waiting on a refresh — open.
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const res = await fetch(url, { signal: controller.signal });
    if (!res.ok) {
      throw new WeatherProviderError(
        `Weather provider returned ${res.status}`, { status: res.status },
      );
    }
    return await res.json();
  } catch (err) {
    if (err instanceof WeatherProviderError) throw err;
    throw new WeatherProviderError(
      err.name === 'AbortError' ? 'Weather provider timed out' : err.message,
    );
  } finally {
    clearTimeout(timer);
  }
}

const round1 = (v) => (v == null ? null : Math.round(Number(v) * 10) / 10);

/**
 * Open-Meteo gives local wall-clock times ("2026-10-12T15:00") plus the offset
 * it used. Take the offset back off to get the real instant.
 */
function localToUtc(localIso, offsetSeconds) {
  return new Date(Date.parse(`${localIso}:00Z`) - (offsetSeconds || 0) * 1000);
}

/** Provider's current-conditions block → our observation shape. */
function normaliseCurrent(payload) {
  const c = payload.current || {};
  return {
    observedAt: c.time ? localToUtc(c.time, payload.utc_offset_seconds) : new Date(),
    tempC: c.temperature_2m ?? null,
    feelsLikeC: c.apparent_temperature ?? null,
    humidityPct: c.relative_humidity_2m ?? null,
    windKmh: round1(c.wind_speed_10m),
    windDeg: c.wind_direction_10m ?? null,
    uvIndex: round1(c.uv_index),
    rainMm: c.precipitation ?? 0,
    ...describe(c.weather_code),
    raw: { source: 'open-meteo', current: c, utcOffsetSeconds: payload.utc_offset_seconds },
  };
}

/**
 * The provider's daily block → one row per Pakistani calendar day.
 *
 * Wind is the day's maximum sustained wind, not an average, because a spray
 * window is ruined by the windiest hour; rain is the day's total, which is what a
 * >50 mm/day threshold is about.
 */
function normaliseForecast(payload) {
  const d = payload.daily || {};
  const hours = daylightHoursByDate(payload.hourly);
  return (d.time || []).map((date, i) => ({
    forecastDate: date,
    minC: d.temperature_2m_min?.[i] ?? null,
    maxC: d.temperature_2m_max?.[i] ?? null,
    meanC: round1(d.temperature_2m_mean?.[i]),
    humidityPct: d.relative_humidity_2m_mean?.[i] ?? null,
    windKmh: round1(d.wind_speed_10m_max?.[i]) ?? 0,
    rainMm: round1(d.precipitation_sum?.[i]) ?? 0,
    rainProbabilityPct: d.precipitation_probability_max?.[i] ?? 0,
    et0Mm: round1(d.et0_fao_evapotranspiration?.[i]),
    hourly: hours.get(date) || null,
    ...describe(d.weather_code?.[i]),
    raw: { source: 'open-meteo', uvIndexMax: d.uv_index_max?.[i] ?? null },
  }));
}

/**
 * The provider's hourly block → daylight slots per local date.
 *
 * Only what spray timing needs, and only 06:00–18:00: nobody sprays at night,
 * and storing 24 slots a day for a week is weight without a use.
 */
function daylightHoursByDate(hourly) {
  const byDate = new Map();
  const times = hourly?.time || [];
  times.forEach((t, i) => {
    const date = t.slice(0, 10);
    const hour = Number(t.slice(11, 13));
    if (hour < FIRST_SPRAY_HOUR || hour > LAST_SPRAY_HOUR) return;
    if (!byDate.has(date)) byDate.set(date, []);
    byDate.get(date).push({
      hour,
      windKmh: round1(hourly.wind_speed_10m?.[i]) ?? 0,
      rainProbabilityPct: hourly.precipitation_probability?.[i] ?? 0,
      rainMm: round1(hourly.precipitation?.[i]) ?? 0,
    });
  });
  return byDate;
}

/**
 * Current conditions and the daily forecast for one point — one request.
 *
 * `forecast` also carries the last PAST_DAYS days, as the provider observed
 * them: they are stored like any other day and read back as history.
 * @returns {Promise<{current: object, forecast: object[]}>}
 */
async function fetchForPoint(lat, lon) {
  const base = process.env.WEATHER_API_BASE || DEFAULT_BASE;
  const params = new URLSearchParams({
    latitude: String(lat),
    longitude: String(lon),
    timezone: TIMEZONE,
    forecast_days: String(FORECAST_DAYS),
    past_days: String(PAST_DAYS),
    wind_speed_unit: 'kmh',
    current: CURRENT_FIELDS.join(','),
    daily: DAILY_FIELDS.join(','),
    hourly: HOURLY_FIELDS.join(','),
  });
  const payload = await getJson(`${base}?${params}`);

  return {
    current: normaliseCurrent(payload),
    forecast: normaliseForecast(payload),
  };
}

/**
 * The archive's daily block → one row per day that has a reading.
 *
 * The archive (ERA5 reanalysis) runs a few days behind and reports those days
 * as nulls. A day with no temperature and no rain is left out rather than
 * stored as a dry 0 °C day.
 */
function normaliseHistory(payload) {
  const d = payload.daily || {};
  return (d.time || [])
    .map((date, i) => ({
      forecastDate: date,
      minC: d.temperature_2m_min?.[i] ?? null,
      maxC: d.temperature_2m_max?.[i] ?? null,
      meanC: round1(d.temperature_2m_mean?.[i]),
      humidityPct: d.relative_humidity_2m_mean?.[i] ?? null,
      rainMm: round1(d.precipitation_sum?.[i]),
      et0Mm: round1(d.et0_fao_evapotranspiration?.[i]),
    }))
    .filter((r) => r.maxC !== null && r.rainMm !== null);
}

/**
 * Daily history for one point between two dates (inclusive) — one request,
 * whatever the span. FR8.6.
 */
async function fetchDailyHistory(lat, lon, from, to) {
  const base = process.env.WEATHER_ARCHIVE_BASE || DEFAULT_ARCHIVE_BASE;
  const params = new URLSearchParams({
    latitude: String(lat),
    longitude: String(lon),
    timezone: TIMEZONE,
    start_date: from,
    end_date: to,
    daily: ARCHIVE_DAILY_FIELDS.join(','),
  });
  // Two years of days is one larger response; give it longer than a forecast.
  return normaliseHistory(await getJson(`${base}?${params}`, 20000));
}

module.exports = {
  fetchForPoint, fetchDailyHistory, isConfigured, normaliseCurrent, normaliseForecast,
  normaliseHistory, daylightHoursByDate, describe,
  WeatherProviderError, MS_TO_KMH, TIMEZONE, FORECAST_DAYS, PAST_DAYS,
};
