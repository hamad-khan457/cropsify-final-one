const repo = require('./weather.repository');
const { assertParcelAccess, accessibleParcelIds } = require('../parcels/parcel.access');

/**
 * ER29's thresholds, as data.
 *
 * Every number here is a product decision someone will want to argue with, so
 * they are declared in one readable place rather than buried in comparisons.
 * `test` is given the day's forecast row and returns a severity, or null.
 */
const ALERT_RULES = {
  heavy_rain: {
    // ER29: >50 mm/day. The 25 mm watch is ours — enough to ruin a spray or a
    // harvest without being a disaster, and worth a heads-up.
    test: (f) => (f.rainMm >= 50 ? 'severe' : f.rainMm >= 25 ? 'watch' : null),
    headline: (f) => `Heavy rain expected — ${f.rainMm} mm`,
    recommendations: [
      'Cancel all spraying operations',
      'Postpone irrigation — the rain will be sufficient',
      'Secure harvested crop in storage before it arrives',
    ],
  },
  heatwave: {
    // ER29: >42 °C.
    test: (f) => (f.maxC >= 45 ? 'severe' : f.maxC >= 42 ? 'warning' : null),
    headline: (f) => `Extreme heat — up to ${Math.round(f.maxC)} °C`,
    recommendations: [
      'Irrigate early morning or after sunset, never at midday',
      'Delay fertiliser application until the heat passes',
      'Check young plants for wilting twice a day',
    ],
  },
  frost: {
    // Frost damage begins above 0 °C at crop height, so the watch sits at 4 °C.
    test: (f) => (f.minC <= 0 ? 'severe' : f.minC <= 4 ? 'warning' : null),
    headline: (f) => `Frost risk — down to ${Math.round(f.minC)} °C`,
    recommendations: [
      'Irrigate the evening before — wet soil holds heat overnight',
      'Cover seedbeds and young transplants if you can',
      'Delay any sowing planned for the morning',
    ],
  },
  high_wind: {
    test: (f) => (f.windKmh >= 60 ? 'severe' : f.windKmh >= 40 ? 'warning' : null),
    headline: (f) => `Strong winds — up to ${Math.round(f.windKmh)} km/h`,
    recommendations: [
      'No spraying — drift will carry chemicals off the field',
      'Stake or tie any tall standing crop',
      'Move loose equipment and covers under shelter',
    ],
  },
  storm: {
    // A storm is the combination, not any one reading. Checked after the others
    // so the more specific alerts still fire in their own right.
    test: (f) => ((f.rainMm >= 25 && f.windKmh >= 40) ? 'severe' : null),
    headline: (f) => `Storm expected — ${f.rainMm} mm with ${Math.round(f.windKmh)} km/h winds`,
    recommendations: [
      'Cancel all field operations for the day',
      'Clear drainage channels before it arrives',
      'Secure stored crop and equipment',
    ],
  },
};

/** ER29: how far ahead a forecast has to be to be worth alerting on. */
const ALERT_HORIZON_DAYS = 2;

/**
 * FR8.10's spray thresholds. Wind is the provider's worst slot for the day, not
 * the average, because a spray window is ruined by the gustiest hour.
 */
const SPRAY = { safeWindKmh: 10, cautionWindKmh: 15, cautionRainPct: 30, unsafeRainPct: 60,
                unsafeRainMm: 2 };

/** A reading older than this is reported as stale rather than as current. */
const STALE_AFTER_MINUTES = 90;

function notFound(what = 'Weather') {
  return Object.assign(new Error(`${what} not found`), { statusCode: 404 });
}

const num = (v) => (v === null || v === undefined ? null : Number(v));

/** A stored forecast row in the shape ALERT_RULES and the spray rater expect. */
function toForecast(row) {
  return {
    forecastDate: row.forecast_date,
    minC: num(row.min_c),
    maxC: num(row.max_c),
    humidityPct: num(row.humidity_pct),
    windKmh: num(row.wind_kmh) ?? 0,
    rainMm: num(row.rain_mm) ?? 0,
    rainProbabilityPct: num(row.rain_probability_pct) ?? 0,
    condition: row.condition,
    conditionCode: row.condition_code,
    fetchedAt: row.fetched_at,
  };
}

/**
 * FR8.10: is this a day to spray?
 *
 * Returns the reason as well as the rating. A manager told "Unsafe" with no
 * explanation will spray anyway; one told "rain likely, 70%" can plan around it.
 */
function rateSprayWindow(forecast) {
  const reasons = [];
  let rating = 'safe';

  if (forecast.rainMm >= SPRAY.unsafeRainMm
      || forecast.rainProbabilityPct >= SPRAY.unsafeRainPct) {
    rating = 'unsafe';
    reasons.push(forecast.rainMm >= SPRAY.unsafeRainMm
      ? `${forecast.rainMm} mm of rain expected — it will wash off`
      : `${forecast.rainProbabilityPct}% chance of rain`);
  }
  if (forecast.windKmh > SPRAY.cautionWindKmh) {
    rating = 'unsafe';
    reasons.push(`Wind ${Math.round(forecast.windKmh)} km/h — spray will drift`);
  } else if (forecast.windKmh > SPRAY.safeWindKmh) {
    if (rating === 'safe') rating = 'caution';
    reasons.push(`Wind ${Math.round(forecast.windKmh)} km/h — borderline`);
  }
  if (rating === 'safe' && forecast.rainProbabilityPct >= SPRAY.cautionRainPct) {
    rating = 'caution';
    reasons.push(`${forecast.rainProbabilityPct}% chance of rain`);
  }
  if (!reasons.length) {
    reasons.push(`Wind ${Math.round(forecast.windKmh)} km/h, rain unlikely`);
  }

  return { date: forecast.forecastDate, rating, reasons,
           windKmh: forecast.windKmh, rainMm: forecast.rainMm,
           rainProbabilityPct: forecast.rainProbabilityPct };
}

/**
 * Which alerts a forecast window justifies.
 *
 * Pure, and exported: the thresholds are the part most likely to be wrong, and
 * they can be tested without a database or a network.
 */
function evaluateAlerts(forecasts, { horizonDays = ALERT_HORIZON_DAYS, today = new Date() } = {}) {
  const cutoff = new Date(today);
  cutoff.setUTCDate(cutoff.getUTCDate() + horizonDays);
  const cutoffDate = cutoff.toISOString().slice(0, 10);
  const todayDate = today.toISOString().slice(0, 10);

  const alerts = [];
  for (const forecast of forecasts) {
    const date = String(forecast.forecastDate).slice(0, 10);
    // ER29 is about what is coming, not what has been.
    if (date < todayDate || date > cutoffDate) continue;

    for (const [eventType, rule] of Object.entries(ALERT_RULES)) {
      const severity = rule.test(forecast);
      if (!severity) continue;
      alerts.push({
        eventType,
        severity,
        forecastDate: date,
        headline: rule.headline(forecast),
        detail: forecast.condition
          ? `Forecast: ${forecast.condition}.`
          : null,
        recommendations: rule.recommendations,
      });
    }
  }
  return alerts;
}

// ---------------------------------------------------------------------------
// Reads
// ---------------------------------------------------------------------------

/**
 * Current conditions, the week ahead, and anything outstanding.
 *
 * Served entirely from the cache. When the last reading is old the response says
 * so — `stale: true` with `ageMinutes` — rather than presenting it as now. LI-7
 * already concedes forecasts are approximate; passing off an hours-old reading as
 * current would turn an approximation into a lie.
 */
async function forParcel(userId, parcelId, { days = 7 } = {}) {
  await assertParcelAccess(userId, parcelId, 'read');

  const [observation, forecastRows, alerts] = await Promise.all([
    repo.latestObservation(parcelId),
    repo.forecastFor(parcelId, days),
    repo.listAlerts([parcelId], { parcelId }),
  ]);

  let current = null;
  if (observation) {
    const ageMinutes = Math.round((Date.now() - new Date(observation.observed_at)) / 60000);
    current = {
      ...observation,
      temp_c: num(observation.temp_c),
      wind_kmh: num(observation.wind_kmh),
      ageMinutes,
      stale: ageMinutes > STALE_AFTER_MINUTES,
    };
  }

  const forecast = forecastRows.map(toForecast);
  return {
    parcelId,
    current,
    forecast,
    alerts,
    // A client that has never been polled needs to know that, not an empty chart.
    hasData: Boolean(observation || forecast.length),
  };
}

async function sprayWindows(userId, parcelId, { days = 5 } = {}) {
  await assertParcelAccess(userId, parcelId, 'read');
  const rows = await repo.forecastFor(parcelId, days);
  return rows.map((row) => rateSprayWindow(toForecast(row)));
}

async function history(userId, parcelId, filters) {
  await assertParcelAccess(userId, parcelId, 'read');
  return repo.history(parcelId, filters);
}

async function listAlerts(userId, filters) {
  let parcelIds = await accessibleParcelIds(userId);
  if (filters.parcelId) {
    await assertParcelAccess(userId, filters.parcelId, 'read');
    parcelIds = [filters.parcelId];
  }
  return repo.listAlerts(parcelIds, filters);
}

/** FR8.8: the card stays up until somebody says they have seen it. */
async function acknowledgeAlert(userId, alertId) {
  const alert = await repo.findAlertById(alertId);
  if (!alert) throw notFound('Alert');
  await assertParcelAccess(userId, alert.parcel_id, 'read');

  const acknowledged = await repo.acknowledgeAlert(alertId, userId);
  // Already acknowledged by the other party — their acknowledgement stands.
  return acknowledged || alert;
}

module.exports = {
  forParcel, sprayWindows, history, listAlerts, acknowledgeAlert,
  evaluateAlerts, rateSprayWindow, toForecast,
  ALERT_RULES, ALERT_HORIZON_DAYS, SPRAY, STALE_AFTER_MINUTES,
};
