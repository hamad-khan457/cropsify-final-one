const repo = require('./weather.repository');
const defaultProvider = require('./weather.provider');
const advisory = require('./weather.advisory');
const irrigation = require('./weather.irrigation');
const satelliteRepo = require('../satellite/satellite.repository');
const { assertParcelAccess, accessibleParcelIds } = require('../parcels/parcel.access');
const { agroRequest, recommendToken } = require('../../utils/agro.client');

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

/**
 * Opening the screen fetches afresh when the stored reading is older than this —
 * the poller runs every 30 minutes, so this only matters for a parcel it has not
 * reached yet (a new one, or just after a restart).
 */
const REFRESH_AFTER_MINUTES = 30;

/** …but never more than once in this window per parcel, however often it is opened. */
const REFRESH_THROTTLE_MINUTES = 5;

/** 'YYYY-MM-DD' in Pakistan time — the calendar the forecast days are stored in. */
function karachiDate(d) {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Karachi', year: 'numeric', month: '2-digit', day: '2-digit',
  }).format(d);
}

/** A 'YYYY-MM-DD' date moved by whole days. */
function addDays(isoDate, days) {
  const d = new Date(`${isoDate}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

function notFound(what = 'Weather') {
  return Object.assign(new Error(`${what} not found`), { statusCode: 404 });
}

function invalid(message, field) {
  return Object.assign(new Error(message), {
    statusCode: 422, errors: field ? [{ field, message }] : undefined,
  });
}

const num = (v) => (v === null || v === undefined ? null : Number(v));

/** A stored forecast row in the shape ALERT_RULES and the spray rater expect. */
function toForecast(row) {
  return {
    forecastDate: row.forecast_date,
    minC: num(row.min_c),
    maxC: num(row.max_c),
    meanC: num(row.mean_c),
    humidityPct: num(row.humidity_pct),
    windKmh: num(row.wind_kmh) ?? 0,
    rainMm: num(row.rain_mm) ?? 0,
    rainProbabilityPct: num(row.rain_probability_pct) ?? 0,
    et0Mm: num(row.et0_mm),
    hourly: row.hourly ?? null,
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
 *
 * With hourly data the day is rated by its best run of calm, dry hours — a day
 * whose afternoon gusts to 20 km/h can still have a perfect 06:00–10:00, and
 * rating it by the gustiest hour would call it Unsafe. Without hourly data the
 * daily rule below stands.
 */
function rateSprayWindow(forecast) {
  if (Array.isArray(forecast.hourly) && forecast.hourly.length) {
    return rateByHour(forecast);
  }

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
           rainProbabilityPct: forecast.rainProbabilityPct, bestWindow: null };
}

function rateByHour(forecast) {
  const best = advisory.bestSprayWindow(forecast.hourly, SPRAY);
  const base = { date: forecast.forecastDate, windKmh: forecast.windKmh, rainMm: forecast.rainMm,
                 rainProbabilityPct: forecast.rainProbabilityPct };
  if (best) {
    return { ...base, rating: best.rating,
             bestWindow: { from: best.from, to: best.to },
             reasons: [`Best ${best.from}–${best.to}: wind up to ${best.maxWindKmh} km/h, `
               + `rain chance up to ${best.maxRainProbabilityPct}%`,
             ...(best.rainSoonAfter
               ? ['Rain is due within 2 hours after — use a rainfast product or wait'] : [])] };
  }
  const calmest = Math.min(...forecast.hourly.map((h) => h.windKmh));
  const driest = Math.min(...forecast.hourly.map((h) => h.rainProbabilityPct));
  const reasons = [];
  if (calmest > SPRAY.cautionWindKmh) reasons.push(`Wind stays above ${Math.round(calmest)} km/h all day — spray will drift`);
  if (driest >= SPRAY.unsafeRainPct) reasons.push(`Rain chance at least ${driest}% all day — it will wash off`);
  if (!reasons.length) reasons.push('No two calm, dry hours in a row');
  return { ...base, rating: 'unsafe', bestWindow: null, reasons };
}

/**
 * Which alerts a forecast window justifies.
 *
 * Pure, and exported: the thresholds are the part most likely to be wrong, and
 * they can be tested without a database or a network.
 */
function evaluateAlerts(forecasts, { horizonDays = ALERT_HORIZON_DAYS, today = new Date() } = {}) {
  // Forecast days are Pakistani days, so "today" has to be one too.
  const todayDate = karachiDate(today);
  const cutoffDate = addDays(todayDate, horizonDays);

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
// Fetching
// ---------------------------------------------------------------------------

/**
 * Fetch one parcel's weather from the provider and store it. Shared by the
 * poller and by a screen opening on an out-of-date parcel.
 *
 * @param parcel {id, lat, lon} — the boundary's centroid (repo.parcelsToPoll)
 * @returns the forecast, so the poller can evaluate alerts on it
 */
async function refreshParcel(parcel, { provider = defaultProvider } = {}) {
  const { current, forecast } = await provider.fetchForPoint(parcel.lat, parcel.lon);
  await repo.upsertObservation(parcel.id, current);
  for (const day of forecast) await repo.upsertForecast(parcel.id, day);
  return forecast;
}

/**
 * Refresh a parcel if its reading is old and it was not just tried. Never
 * throws: if the provider is down, the screen still gets the stored reading,
 * labelled with its age.
 */
async function refreshIfOld(parcelId, observation, provider) {
  const ageMin = observation
    ? (Date.now() - new Date(observation.observed_at)) / 60000
    : Infinity;
  if (ageMin <= REFRESH_AFTER_MINUTES) return false;

  const fetchedAt = await repo.lastFetchedAt(parcelId);
  if (fetchedAt && (Date.now() - new Date(fetchedAt)) / 60000 < REFRESH_THROTTLE_MINUTES) {
    return false;
  }

  const [parcel] = await repo.parcelsToPoll([parcelId]);
  if (!parcel) return false; // no boundary drawn: no coordinate to ask about
  try {
    await refreshParcel(parcel, { provider });
    return true;
  } catch (err) {
    console.error('[weather] on-demand refresh failed', parcelId, err.message);
    return false;
  }
}

// ---------------------------------------------------------------------------
// Reads
// ---------------------------------------------------------------------------

/**
 * Current conditions, the week ahead, and anything outstanding.
 *
 * Served from the cache, fetched afresh first when the stored reading is older
 * than REFRESH_AFTER_MINUTES. When the reading is still old after that (the
 * provider was down) the response says so — `stale: true` with `ageMinutes` —
 * rather than presenting it as now. LI-7 already concedes forecasts are
 * approximate; passing off an hours-old reading as current would turn an
 * approximation into a lie.
 */
async function forParcel(userId, parcelId, { days = 7, provider = defaultProvider } = {}) {
  await assertParcelAccess(userId, parcelId, 'read');

  await refreshIfOld(parcelId, await repo.latestObservation(parcelId), provider);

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

  // The hourly slots are for spray timing, served by their own endpoint.
  const forecast = forecastRows.map(toForecast).map(({ hourly, ...day }) => day);
  return {
    parcelId,
    current,
    forecast,
    alerts,
    // A client that has never been polled needs to know that, not an empty chart.
    hasData: Boolean(observation || forecast.length),
  };
}

/**
 * Every parcel the caller can see, with its latest reading and open alerts — the
 * row of parcels the weather screen switches between. Cache only: refreshing all
 * of them would make opening the screen wait on one request per parcel.
 */
async function parcelSummaries(userId) {
  const rows = await repo.summaries(await accessibleParcelIds(userId));
  return rows.map((r) => ({
    ...r,
    temp_c: num(r.temp_c),
    ageMinutes: r.observed_at
      ? Math.round((Date.now() - new Date(r.observed_at)) / 60000)
      : null,
  }));
}

async function sprayWindows(userId, parcelId, { days = 5 } = {}) {
  await assertParcelAccess(userId, parcelId, 'read');
  const rows = await repo.forecastFor(parcelId, days);
  return rows.map((row) => rateSprayWindow(toForecast(row)));
}

// ---------------------------------------------------------------------------
// The crop advisory (FR8.4, FR8.9, FE-5)
// ---------------------------------------------------------------------------

/** Crop records change only when an admin edits the knowledge base. */
const CROP_CACHE_MINUTES = 360;
const cropCache = new Map();

/**
 * The crop's knowledge-base record (Kc, temperature limits, rooting depth) from
 * the agro service, cached. Null — never a throw — when the service is down:
 * the advisory then falls back to what it can say without the crop's figures.
 */
async function loadCrop(cropId) {
  if (!cropId) return null;
  const hit = cropCache.get(cropId);
  if (hit && Date.now() - hit.at < CROP_CACHE_MINUTES * 60000) return hit.crop;
  try {
    const { data } = await agroRequest('GET', `/crops/${encodeURIComponent(cropId)}`,
                                       { token: recommendToken() });
    cropCache.set(cropId, { crop: data, at: Date.now() });
    return data;
  } catch (err) {
    console.error('[weather] could not read crop', cropId, err.message);
    return null;
  }
}

/** How far back the advisory reads stored days — the water balance's longest look. */
const ADVISORY_PAST_DAYS = 21;

/**
 * What to do about the weather on this parcel, given the crop and its stage.
 *
 * Read-only over stored weather: the poller has already fetched it. Without an
 * active plan the advice is general and says so (`general: true`).
 */
async function cropAdvisory(userId, parcelId, { cropLoader = loadCrop } = {}) {
  await assertParcelAccess(userId, parcelId, 'read');
  return advisoryForParcel(parcelId, { cropLoader });
}

/**
 * The advisory itself, with no caller to check — for the agents, which act for
 * the system (the disease early-warning agent reads its disease watch). Every
 * user-facing path goes through cropAdvisory above.
 */
async function advisoryForParcel(parcelId, { cropLoader = loadCrop } = {}) {
  const [plan, past, ahead] = await Promise.all([
    repo.activePlanContext(parcelId),
    repo.recentDays(parcelId, ADVISORY_PAST_DAYS),
    repo.forecastFor(parcelId, 7),
  ]);
  const crop = plan ? await cropLoader(plan.cropId) : null;
  const days = [...past, ...ahead].map(toForecast);

  const result = advisory.buildAdvisories({
    plan, crop, soilType: plan?.soilType, days, today: karachiDate(new Date()), spray: SPRAY,
  });

  return {
    parcelId,
    crop: plan ? { id: plan.cropId, name: crop?.name_en || plan.cropName } : null,
    stage: result.stage,
    kc: result.kc,
    general: result.general,
    advisories: result.advisories,
    waterBalance: result.waterBalance,
    calendarChanges: plan?.calendarChanges || [],
    hasData: days.length > 0,
  };
}

/**
 * Where the parcel's crop is on `date` (YYYY-MM-DD, Pakistan time): the stage of
 * its active season and the day counts the AI farm agent reports, or null without
 * a season. `stage` may be 'before_sowing' or 'after_harvest'.
 */
async function cropStageOn(parcelId, date) {
  const plan = await repo.activePlanContext(parcelId);
  if (!plan) return null;
  const s = advisory.stageOn(plan, date);
  if (!s) return null;
  return { ...s, planId: plan.planId, cropId: plan.cropId, cropName: plan.cropName,
           sowingDate: plan.sowingDate, harvestDate: plan.harvestDate };
}

/**
 * The disease weather watch for one parcel, for the disease early-warning
 * agent: is the coming weather what this crop's main disease needs?
 *
 * Read straight from the rule rather than from cropAdvisory(), which keeps only
 * the five most urgent items — a medium-severity watch can be cut from that
 * list on a busy day, and the agent must not miss it for that reason.
 *
 * @returns {Promise<object|null>} the watch item plus the season it is about, or null
 */
async function diseaseWatchForParcel(parcelId, { now = new Date() } = {}) {
  const plan = await repo.activePlanContext(parcelId);
  if (!plan) return null;
  const today = karachiDate(now);
  const stage = advisory.stageOn(plan, today)?.stage;
  if (!stage) return null;

  const ahead = (await repo.forecastFor(parcelId, 7)).map(toForecast);
  const watch = advisory.diseaseWatch(ahead, plan.cropId, plan.cropName, stage, today);
  if (!watch) return null;
  return {
    ...watch,
    disease: advisory.DISEASE_WEATHER[plan.cropId].disease,
    cropId: plan.cropId,
    cropName: plan.cropName,
    stage,
    today,
  };
}

// ---------------------------------------------------------------------------
// Irrigation plan (M1 FE-9)
// ---------------------------------------------------------------------------

/** The latest clear satellite pass, for the canopy-moisture cross-check. Null if none. */
async function latestUsableScene(parcelId) {
  const scene = await satelliteRepo.latestScene(parcelId, { status: 'usable' });
  if (!scene) return null;
  return {
    acquiredOn: scene.acquired_on,
    ndmiMean: num(scene.ndmi_mean),
    ndviMean: num(scene.ndvi_mean),
  };
}

async function buildIrrigationPlan(parcelId, { cropLoader, sceneLoader }) {
  const [plan, past, ahead, scene] = await Promise.all([
    repo.activePlanContext(parcelId),
    repo.recentDays(parcelId, ADVISORY_PAST_DAYS),
    repo.forecastFor(parcelId, 7),
    sceneLoader(parcelId),
  ]);
  const crop = plan ? await cropLoader(plan.cropId) : null;
  const days = [...past, ...ahead].map(toForecast);
  const today = karachiDate(new Date());
  return {
    plan,
    today,
    result: irrigation.irrigationPlan({ plan, crop, days, scene, today }),
  };
}

/**
 * When the parcel next needs water, how much, and how the calendar's waterings
 * compare. Read-only; whoever can see the parcel can see its plan.
 */
async function irrigationPlan(userId, parcelId,
  { cropLoader = loadCrop, sceneLoader = latestUsableScene } = {}) {
  await assertParcelAccess(userId, parcelId, 'read');
  const { result } = await buildIrrigationPlan(parcelId, { cropLoader, sceneLoader });
  return { parcelId, ...result };
}

/**
 * Put the plan's watering on the calendar and give it to someone (FE-9: "plan
 * irrigation schedules accordingly").
 *
 * The date must be one the plan itself chose, and the amount is recomputed here —
 * a client never says how much water a field needs. The watering goes through
 * plan.service so it lands on the season's calendar, which is what the water
 * balance counts from once it is done. It goes to the parcel's manager, as every
 * calendar task does; they hand it to a worker from there.
 */
async function scheduleIrrigation(userId, parcelId, { date } = {},
  { cropLoader = loadCrop, sceneLoader = latestUsableScene } = {}) {
  await assertParcelAccess(userId, parcelId, 'write');
  return scheduleIrrigationFor(parcelId, { date }, { cropLoader, sceneLoader });
}

/**
 * The irrigation plan for the system's own use (the irrigation agent), with no
 * caller to check. Same computation as irrigationPlan().
 */
async function irrigationPlanForParcel(parcelId,
  { cropLoader = loadCrop, sceneLoader = latestUsableScene } = {}) {
  return buildIrrigationPlan(parcelId, { cropLoader, sceneLoader });
}

/**
 * Put the plan's watering on the calendar, for a caller already cleared — a
 * person through scheduleIrrigation(), or the irrigation agent. The date must
 * still be one the plan chose, and the amount is recomputed here either way.
 */
async function scheduleIrrigationFor(parcelId, { date } = {},
  { cropLoader = loadCrop, sceneLoader = latestUsableScene } = {}) {
  const { plan, today, result } = await buildIrrigationPlan(parcelId, { cropLoader, sceneLoader });
  if (result.status !== 'ok') throw invalid(result.message, 'parcelId');

  const day = date
    ? result.days.find((d) => d.date === date && d.action === 'irrigate')
    : result.days.find((d) => d.action === 'irrigate');
  if (!day) {
    throw invalid(date
      ? `The plan does not call for irrigation on ${date}. Pick one of the days it marks "irrigate".`
      : 'The plan does not call for irrigation in the next 7 days.', 'date');
  }

  const w = day.water;
  const volume = w.volumeM3 != null ? `, about ${w.volumeM3} m³ over ${plan.areaAcres} acres` : '';
  const instructions = [
    `Apply about ${w.grossMm} mm (${w.grossInches} in)${volume}.`,
    day.reason,
    `That is ${w.netMm} mm for the roots at ${Math.round(result.efficiency * 100)}% `
      + `${result.method} application efficiency.`,
    result.basis,
  ].join('\n');

  const planService = require('../plans/plan.service');
  return planService.scheduleIrrigationFor({
    planId: plan.planId,
    parcelId,
    date: day.date,
    title: `Irrigate ${plan.parcelName} — ~${w.grossMm} mm`,
    instructions,
    reason: `Irrigation plan: ${day.reason}`,
    priority: day.date === today ? 'high' : 'medium',
  });
}

// ---------------------------------------------------------------------------
// History (FR8.6, FE-3)
// ---------------------------------------------------------------------------

/** FR8.6: "up to two years". */
const HISTORY_MAX_DAYS = 730;
const HISTORY_DEFAULT_DAYS = 365;

/**
 * Season windows for the crop-history comparison, by the season's *harvest*
 * year — a Rabi 2026 crop was sown in November 2025.
 */
const SEASON_WINDOWS = {
  rabi: (y) => [`${y - 1}-11-01`, `${y}-04-30`],
  kharif: (y) => [`${y}-05-01`, `${y}-10-31`],
  zaid: (y) => [`${y}-03-01`, `${y}-06-30`],
};

/** A season compared with past years only when this share of its days is recorded. */
const MIN_COVERAGE = 0.8;

const avg = (xs) => (xs.length ? xs.reduce((a, b) => a + b, 0) / xs.length : null);
const r1 = (v) => (v == null ? null : Math.round(v * 10) / 10);

function spanDays(from, to) {
  return advisory.daysBetween(from, to) + 1;
}

/** Rain total and mean temperature over the recorded days between two dates. */
function summarise(rows, from, to) {
  const inside = rows.filter((r) => r.day >= from && r.day <= to);
  return {
    daysRecorded: inside.length,
    coverage: inside.length / Math.max(1, spanDays(from, to)),
    rainMm: r1(inside.reduce((a, r) => a + (r.rainMm || 0), 0)),
    meanTempC: r1(avg(inside.map((r) => r.avgTempC).filter((v) => v != null))),
  };
}

/** The same calendar dates `years` earlier ('02-29' falls back to '02-28'). */
function yearsBack(isoDate, years) {
  const y = Number(isoDate.slice(0, 4)) - years;
  const md = isoDate.slice(5) === '02-29' ? '02-28' : isoDate.slice(5);
  return `${y}-${md}`;
}

/**
 * This season so far against the same dates in the two seasons before — the
 * comparison a landowner budgets irrigation from ("40% less rain than normal").
 */
function thisSeasonVsNormal(rows, today) {
  const y = Number(today.slice(0, 4));
  const m = Number(today.slice(5, 7));
  const [season, start] = m >= 11 ? ['rabi', `${y}-11-01`]
    : m <= 4 ? ['rabi', `${y - 1}-11-01`]
      : ['kharif', `${y}-05-01`];
  const end = addDays(today, -1);
  if (end < start) return null;

  const now = summarise(rows, start, end);
  const past = [1, 2]
    .map((k) => ({ year: Number(start.slice(0, 4)) - k,
                   ...summarise(rows, yearsBack(start, k), yearsBack(end, k)) }))
    .filter((p) => p.coverage >= MIN_COVERAGE);

  const normalRain = past.length ? r1(avg(past.map((p) => p.rainMm))) : null;
  const normalTemp = past.length ? r1(avg(past.map((p) => p.meanTempC).filter((v) => v != null))) : null;
  const comparable = now.coverage >= MIN_COVERAGE && past.length > 0;

  return {
    season,
    from: start,
    to: end,
    rainMm: now.rainMm,
    meanTempC: now.meanTempC,
    daysRecorded: now.daysRecorded,
    comparedSeasons: past.map((p) => p.year),
    normalRainMm: normalRain,
    normalMeanTempC: normalTemp,
    rainDiffPct: comparable && normalRain > 0
      ? Math.round(((now.rainMm - normalRain) / normalRain) * 100) : null,
    tempDiffC: comparable && normalTemp != null && now.meanTempC != null
      ? r1(now.meanTempC - normalTemp) : null,
  };
}

function byMonth(days) {
  const months = new Map();
  for (const d of days) {
    const key = d.day.slice(0, 7);
    if (!months.has(key)) months.set(key, []);
    months.get(key).push(d);
  }
  return [...months.entries()]
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([month, rows]) => ({
      month,
      rainMm: r1(rows.reduce((a, r) => a + (r.rainMm || 0), 0)),
      meanTempC: r1(avg(rows.map((r) => r.avgTempC).filter((v) => v != null))),
      maxTempC: r1(Math.max(...rows.map((r) => r.maxTempC ?? -Infinity))),
      minTempC: r1(Math.min(...rows.map((r) => r.minTempC ?? Infinity))),
      daysRecorded: rows.length,
    }));
}

/**
 * FR8.6 / FE-3: past weather, summarised, beside how the parcel's crops did.
 *
 * Everything returned is derived here from stored days — the client draws it,
 * it does not compute it.
 */
async function history(userId, parcelId, { from, to } = {}) {
  await assertParcelAccess(userId, parcelId, 'read');

  const today = karachiDate(new Date());
  const earliest = addDays(today, -HISTORY_MAX_DAYS);
  let start = from ? String(from).slice(0, 10) : addDays(today, -HISTORY_DEFAULT_DAYS);
  let end = to ? String(to).slice(0, 10) : today;
  if (start < earliest) start = earliest;
  if (end > today) end = today;
  if (start > end) throw invalid('from must be on or before to', 'from');

  const [stored, crops] = await Promise.all([
    repo.history(parcelId, { from: earliest, to: today }),
    repo.cropHistory(parcelId),
  ]);
  const all = stored.map((r) => ({
    day: r.day,
    avgTempC: num(r.avg_temp_c),
    minTempC: num(r.min_temp_c),
    maxTempC: num(r.max_temp_c),
    humidityPct: num(r.avg_humidity_pct),
    rainMm: num(r.rain_mm),
    et0Mm: num(r.et0_mm),
    source: r.source,
  }));
  const days = all.filter((d) => d.day >= start && d.day <= end);
  const temps = days.map((d) => d.avgTempC).filter((v) => v != null);

  return {
    parcelId,
    from: start,
    to: end,
    earliest,
    days,
    months: byMonth(days),
    totals: {
      daysRecorded: days.length,
      rainMm: r1(days.reduce((a, d) => a + (d.rainMm || 0), 0)),
      rainyDays: days.filter((d) => (d.rainMm || 0) >= 1).length,
      meanTempC: r1(avg(temps)),
      maxTempC: days.length ? r1(Math.max(...days.map((d) => d.maxTempC ?? -Infinity))) : null,
      minTempC: days.length ? r1(Math.min(...days.map((d) => d.minTempC ?? Infinity))) : null,
    },
    // FE-3: each recorded season's weather beside its yield. A season with too
    // few recorded days says so (`complete: false`) instead of comparing a
    // fragment.
    seasons: crops
      .filter((c) => SEASON_WINDOWS[c.season])
      .map((c) => {
        const [sFrom, sTo] = SEASON_WINDOWS[c.season](c.year);
        const w = summarise(all, sFrom, sTo);
        return {
          cropHistoryId: c.id,
          cropName: c.crop_name,
          season: c.season,
          year: c.year,
          yieldMds: num(c.yield_mds),
          from: sFrom,
          to: sTo,
          rainMm: w.daysRecorded ? w.rainMm : null,
          meanTempC: w.meanTempC,
          daysRecorded: w.daysRecorded,
          complete: w.coverage >= MIN_COVERAGE,
        };
      }),
    thisSeason: thisSeasonVsNormal(all, today),
  };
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

/** Alerts serious enough to send the manager to the field, not just notify (M9 FE-6). */
const TASK_SEVERITIES = ['severe', 'warning'];

/**
 * The protection task for a weather alert (M9 FE-6, the risk agent): the alert's
 * crop-specific action first, then the rule's general steps, due on the morning
 * of the event in Pakistan (06:00 PKT) - or within 3 hours when that is sooner
 * than the time left. Null for an alert too mild to send anyone out for.
 *
 * Pure, so its wording and due time are tested without a forecast or a database.
 */
function protectionTask(alert, { parcelName, now = new Date() } = {}) {
  if (!TASK_SEVERITIES.includes(alert.severity)) return null;
  const steps = (alert.recommendations || []).map((r) => `- ${r}`).join('\n');
  const eventMorning = new Date(`${alert.forecastDate}T01:00:00Z`);     // 06:00 PKT
  const soonest = new Date(now.getTime() + 3 * 3600 * 1000);
  return {
    taskTitle: `Protect the crop: ${alert.headline}${parcelName ? ` (${parcelName})` : ''}`.slice(0, 200),
    taskInstructions: [
      `Weather alert for ${alert.forecastDate}: ${alert.headline}.`,
      alert.detail,
      steps ? `Before then:\n${steps}` : null,
      'Mark this task done once the field is protected, with a photo.',
    ].filter(Boolean).join('\n\n'),
    priority: alert.severity === 'severe' ? 'high' : 'medium',
    dueAt: eventMorning > soonest ? eventMorning : soonest,
  };
}

module.exports = {
  protectionTask, TASK_SEVERITIES,
  forParcel, parcelSummaries, sprayWindows, history, cropAdvisory, listAlerts, acknowledgeAlert,
  irrigationPlan, scheduleIrrigation,
  // The agents' entry points: the same computations, without a caller to check.
  advisoryForParcel, irrigationPlanForParcel, scheduleIrrigationFor, diseaseWatchForParcel,
  cropStageOn, refreshParcel, evaluateAlerts, rateSprayWindow, toForecast, karachiDate, addDays, loadCrop,
  thisSeasonVsNormal,
  ALERT_RULES, ALERT_HORIZON_DAYS, SPRAY, STALE_AFTER_MINUTES,
  REFRESH_AFTER_MINUTES, REFRESH_THROTTLE_MINUTES, HISTORY_MAX_DAYS, SEASON_WINDOWS,
};
