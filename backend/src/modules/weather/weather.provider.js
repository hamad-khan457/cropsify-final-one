/**
 * The only place that talks to a weather provider.
 *
 * Everything else in this module reads the database, so swapping OpenWeatherMap
 * for another source — or stubbing it in tests — touches this file alone. The
 * job accepts a provider argument for exactly that reason.
 *
 * LI-7 is honest about forecasts being approximate for a specific field. What
 * this module must never do is turn "we do not know" into a confident wrong
 * answer, so a failure here surfaces as an error the caller can report, and the
 * API falls back to the last stored reading *with its age attached*.
 */
const API_BASE = 'https://api.openweathermap.org/data/2.5';

/** Provider gusts are m/s; everything downstream is km/h. */
const MS_TO_KMH = 3.6;

class WeatherProviderError extends Error {
  constructor(message, { status } = {}) {
    super(message);
    this.name = 'WeatherProviderError';
    this.status = status;
  }
}

function apiKey() {
  return process.env.OPENWEATHER_API_KEY || null;
}

/** Whether a real provider is configured at all. Jobs no-op loudly when not. */
function isConfigured() {
  return Boolean(apiKey());
}

async function getJson(url, timeoutMs = 8000) {
  // A hung provider must not hold a job open indefinitely.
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

/** Provider's current-conditions payload → our observation shape. */
function normaliseCurrent(payload) {
  return {
    observedAt: new Date((payload.dt || Date.now() / 1000) * 1000),
    tempC: payload.main?.temp ?? null,
    feelsLikeC: payload.main?.feels_like ?? null,
    humidityPct: payload.main?.humidity ?? null,
    windKmh: payload.wind?.speed == null ? null
      : Math.round(payload.wind.speed * MS_TO_KMH * 10) / 10,
    windDeg: payload.wind?.deg ?? null,
    // The free current-weather endpoint carries no UV index; the field exists so
    // a richer provider can fill it without a schema change.
    uvIndex: payload.uvi ?? null,
    rainMm: payload.rain?.['1h'] ?? payload.rain?.['3h'] ?? 0,
    condition: payload.weather?.[0]?.description ?? null,
    conditionCode: payload.weather?.[0]?.main ?? null,
    raw: payload,
  };
}

/**
 * The 3-hourly forecast list collapsed into days.
 *
 * Daily forecasts are a paid tier, so this aggregates the free 5-day/3-hour feed:
 * min and max across the day's slots, rain summed rather than averaged (total
 * fall is what matters for a >50 mm/day threshold), and the worst wind kept
 * because a spray window is ruined by the gustiest hour, not the mean.
 */
function normaliseForecast(payload) {
  const byDate = new Map();

  for (const slot of payload.list || []) {
    const date = new Date(slot.dt * 1000).toISOString().slice(0, 10);
    const day = byDate.get(date) || {
      forecastDate: date, minC: null, maxC: null, humidityTotal: 0, slots: 0,
      windKmh: 0, rainMm: 0, rainProbabilityPct: 0, condition: null,
      conditionCode: null, raw: [],
    };

    const temp = slot.main?.temp;
    if (temp != null) {
      day.minC = day.minC === null ? temp : Math.min(day.minC, temp);
      day.maxC = day.maxC === null ? temp : Math.max(day.maxC, temp);
    }
    day.humidityTotal += slot.main?.humidity ?? 0;
    day.slots += 1;
    day.windKmh = Math.max(day.windKmh,
      Math.round((slot.wind?.speed ?? 0) * MS_TO_KMH * 10) / 10);
    day.rainMm += slot.rain?.['3h'] ?? 0;
    day.rainProbabilityPct = Math.max(day.rainProbabilityPct,
      Math.round((slot.pop ?? 0) * 100));

    // Midday is the slot people picture when they think of the day's weather.
    const hour = new Date(slot.dt * 1000).getUTCHours();
    if (day.condition === null || (hour >= 6 && hour <= 9)) {
      day.condition = slot.weather?.[0]?.description ?? day.condition;
      day.conditionCode = slot.weather?.[0]?.main ?? day.conditionCode;
    }
    day.raw.push(slot);
    byDate.set(date, day);
  }

  return [...byDate.values()].map((day) => ({
    forecastDate: day.forecastDate,
    minC: day.minC,
    maxC: day.maxC,
    humidityPct: day.slots ? Math.round(day.humidityTotal / day.slots) : null,
    windKmh: day.windKmh,
    rainMm: Math.round(day.rainMm * 10) / 10,
    rainProbabilityPct: day.rainProbabilityPct,
    condition: day.condition,
    conditionCode: day.conditionCode,
    raw: { slots: day.raw.length },
  }));
}

/**
 * Current conditions and the daily forecast for one point.
 * @returns {Promise<{current: object, forecast: object[]}>}
 */
async function fetchForPoint(lat, lon) {
  const key = apiKey();
  if (!key) throw new WeatherProviderError('OPENWEATHER_API_KEY is not set');

  const params = `lat=${lat}&lon=${lon}&units=metric&appid=${key}`;
  // Both in flight together: two sequential round trips per parcel adds up fast
  // across a farm's worth of them.
  const [current, forecast] = await Promise.all([
    getJson(`${API_BASE}/weather?${params}`),
    getJson(`${API_BASE}/forecast?${params}`),
  ]);

  return {
    current: normaliseCurrent(current),
    forecast: normaliseForecast(forecast),
  };
}

module.exports = {
  fetchForPoint, isConfigured, normaliseCurrent, normaliseForecast,
  WeatherProviderError, MS_TO_KMH,
};
