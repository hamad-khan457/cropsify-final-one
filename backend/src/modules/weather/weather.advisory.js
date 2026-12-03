/**
 * The crop advisory (FR8.4, FR8.9, FE-5) and the crop-specific line on an
 * extreme-weather alert (FE-2).
 *
 * Pure: the parcel's season, the crop's knowledge-base record and the stored
 * weather days go in; a short, ranked list of advice comes out. No database,
 * no network — every rule here can be tested with plain objects.
 *
 * The numbers come from the knowledge base and the provider, not from this file:
 *   - crop water use     ET0 (FAO reference evapotranspiration, from Open-Meteo)
 *                        × Kc for the crop's stage (crops.kc, FAO-56 Table 12)
 *   - water the root zone can give before the crop is stressed
 *                        p (crops.depletion_fraction_p) × soil water per metre
 *                        (FAO-56 Table 19, by the parcel's soil type)
 *                        × rooting depth (crops.rooting_depth_m, grown through
 *                        the early stages as FAO-56 describes)
 *   - heat and cold      the crop's own limits (crops.temperature_c)
 * What *is* declared here — the soil table, the effective-rain rule, the disease
 * weather bands — is declared once, readable, and stated in each advice's basis.
 *
 * Every item says what it rests on (`basis`), and an assumption is named rather
 * than hidden: a water balance that does not know when the field was last
 * watered says which date it assumed.
 */

const DAY_MS = 86400000;

/** Whole days from ISO date `a` to ISO date `b`. */
function daysBetween(a, b) {
  return Math.round((Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / DAY_MS);
}

function addDays(isoDate, days) {
  const d = new Date(`${isoDate}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

const round = (v, dp = 0) => (v == null ? null : Math.round(v * 10 ** dp) / 10 ** dp);
const sum = (xs) => xs.reduce((a, b) => a + b, 0);

function dayLabel(isoDate, today) {
  const offset = daysBetween(today, isoDate);
  if (offset === 0) return 'today';
  if (offset === 1) return 'tomorrow';
  return new Date(`${isoDate}T00:00:00Z`)
    .toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', timeZone: 'UTC' });
}

// ---------------------------------------------------------------------------
// Declared figures
// ---------------------------------------------------------------------------

/**
 * Plant-available water per metre of soil, mm (FAO-56 Table 19: θFC − θWP,
 * midpoint of the range × 1000). Matched on the parcel's free-text soil type,
 * most specific texture first.
 */
const SOIL_WATER = [
  // The app stores 'sandy-loam', the form shows 'Sandy loam': space, hyphen or
  // underscore all separate the words.
  [/sandy[\s_-]*loam/i, 130], [/loamy[\s_-]*sand/i, 90], [/sand/i, 80],
  [/silt\w*[\s_-]*clay/i, 160], [/clay[\s_-]*loam/i, 155], [/clay/i, 160],
  [/silt[\s_-]*loam/i, 160], [/silt/i, 180], [/loam/i, 155],
];
/** When the soil type is unknown — a medium loam, said so in the basis. */
const DEFAULT_SOIL_WATER = 140;

/** Roots at sowing, m. They reach the crop's depth by mid-season (FAO-56 §8). */
const ROOT_DEPTH_AT_SOWING_M = 0.3;

/**
 * A daily rain below 5 mm wets the surface and evaporates; above it, about 80%
 * reaches the roots. A common field rule (FAO's dependable-rain approach,
 * simplified to one day) — coarse, and stated in the basis.
 */
const EFFECTIVE_RAIN = { minMm: 5, share: 0.8 };
const effectiveRain = (mm) => (mm >= EFFECTIVE_RAIN.minMm ? mm * EFFECTIVE_RAIN.share : 0);

/** Dry hours a spray needs after application before rain stops washing it off. */
const RAINFAST_HOURS = 2;

/** Without a calendar irrigation, assume the field was watered this long ago. */
const ASSUMED_LAST_WATERING_DAYS = 14;
/** …and never look back further than this — older than that, we cannot know. */
const MAX_BALANCE_DAYS = 21;

/**
 * Weather that favours a crop's main foliar disease: at least `humidity`% mean
 * humidity with a mean temperature inside the band, on two of the next three
 * days. General plant-pathology bands — it raises a *watch*, never a diagnosis;
 * the action is to scan the leaves (Module 6).
 */
const DISEASE_WEATHER = {
  wheat: { disease: 'yellow (stripe) rust', minC: 10, maxC: 20, humidity: 80 },
  barley: { disease: 'yellow (stripe) rust', minC: 10, maxC: 20, humidity: 80 },
  rice_basmati: { disease: 'rice blast', minC: 20, maxC: 28, humidity: 85 },
  rice_coarse: { disease: 'rice blast', minC: 20, maxC: 28, humidity: 85 },
  potato: { disease: 'late blight', minC: 10, maxC: 25, humidity: 85 },
  tomato: { disease: 'late blight', minC: 10, maxC: 25, humidity: 85 },
  maize: { disease: 'leaf blight', minC: 18, maxC: 27, humidity: 80 },
  chickpea: { disease: 'Ascochyta blight', minC: 15, maxC: 25, humidity: 80 },
  cotton: { disease: 'boll rot', minC: 25, maxC: 35, humidity: 80,
            stages: ['mid_season', 'late_season'] },
};

/** Crops tall enough to lodge (fall over) in strong wind once they are grown. */
const LODGING_CROPS = new Set(['wheat', 'barley', 'rice_basmati', 'rice_coarse', 'maize',
  'sugarcane', 'cotton', 'sorghum', 'pearl_millet']);

const STAGE_NAME = {
  initial: 'establishment',
  development: 'vegetative growth',
  mid_season: 'flowering and grain fill',
  late_season: 'ripening',
};

const SEVERITY_RANK = { high: 0, medium: 1, info: 2 };
const MAX_ITEMS = 5;
const MIN_ITEMS = 3;

// ---------------------------------------------------------------------------
// The season: stage, Kc, roots
// ---------------------------------------------------------------------------

/**
 * Where the crop is on `date`, from the plan's FAO-56 stage boundaries (day
 * offsets from sowing, stored when the plan was generated).
 */
function stageOn(plan, date) {
  if (!plan?.sowingDate) return null;
  const offset = daysBetween(plan.sowingDate, date);
  if (offset < 0) return { stage: 'before_sowing', offset };
  if (plan.harvestDate && date > plan.harvestDate) return { stage: 'after_harvest', offset };

  const b = plan.stageBoundaries || [];
  if (!b.length) return { stage: null, offset };
  const hit = b.find((s) => offset >= s.startDay && offset < s.endDay) || b[b.length - 1];
  return { stage: hit.stage, offset, startDay: hit.startDay, endDay: hit.endDay };
}

const growing = (s) => Boolean(s && STAGE_NAME[s.stage]);

/**
 * The crop coefficient on `date` — FAO-56's curve: flat at Kc ini, rising
 * through development to Kc mid, flat through mid-season, falling to Kc end.
 */
function kcOn(plan, kc, date) {
  const s = stageOn(plan, date);
  if (!kc || !growing(s)) return null;
  const span = Math.max(1, s.endDay - s.startDay);
  const f = Math.min(1, Math.max(0, (s.offset - s.startDay) / span));
  switch (s.stage) {
    case 'initial': return kc.initial;
    case 'development': return kc.initial + (kc.mid - kc.initial) * f;
    case 'mid_season': return kc.mid;
    case 'late_season': return kc.mid + (kc.end - kc.mid) * f;
    default: return null;
  }
}

/** Rooting depth on `date`: grows linearly from sowing to the start of mid-season. */
function rootDepthOn(plan, crop, date) {
  const zMax = crop?.rooting_depth_m?.min ?? 1.0;
  const zMin = Math.min(ROOT_DEPTH_AT_SOWING_M, zMax);
  const s = stageOn(plan, date);
  if (!s || s.offset <= 0) return zMin;
  const mid = (plan.stageBoundaries || []).find((b) => b.stage === 'mid_season');
  if (!mid || s.offset >= mid.startDay) return zMax;
  return zMin + (zMax - zMin) * (s.offset / Math.max(1, mid.startDay));
}

function soilWaterPerM(soilType) {
  if (!soilType) return { mmPerM: DEFAULT_SOIL_WATER, assumed: true };
  const hit = SOIL_WATER.find(([re]) => re.test(soilType));
  return hit ? { mmPerM: hit[1], assumed: false } : { mmPerM: DEFAULT_SOIL_WATER, assumed: true };
}

// ---------------------------------------------------------------------------
// Water balance — the irrigation advice
// ---------------------------------------------------------------------------

/**
 * How much water the crop has drawn from the root zone since it was last
 * watered, against how much it can draw before it is stressed.
 *
 * @param days  stored weather days (past and forecast), each { forecastDate,
 *              et0Mm, rainMm }
 * @param lastIrrigationDate  the calendar's latest irrigation before today
 * @param wateredToday  an irrigation on today's date is marked done: the root
 *              zone is full, whatever the days before it say
 * @returns null when there is no crop, no Kc, or fewer than 3 recorded days
 */
function waterBalance({
  plan, crop, soilType, days, today, lastIrrigationDate = plan?.lastIrrigationDate ?? null,
  wateredToday = Boolean(plan?.wateredToday),
}) {
  if (!plan || !crop?.kc || !growing(stageOn(plan, today))) return null;

  // Where the count starts: the last watering we know of, or an assumption we name.
  const floor = addDays(today, -MAX_BALANCE_DAYS);
  let since; let sinceSource;
  if (wateredToday) {
    since = today; sinceSource = 'watered_today';
  } else if (lastIrrigationDate && lastIrrigationDate >= floor && lastIrrigationDate < today) {
    since = lastIrrigationDate; sinceSource = 'calendar_irrigation';
  } else if (plan.sowingDate >= addDays(today, -ASSUMED_LAST_WATERING_DAYS)
             && plan.sowingDate < today) {
    since = plan.sowingDate; sinceSource = 'sowing';
  } else {
    since = addDays(today, -ASSUMED_LAST_WATERING_DAYS); sinceSource = 'assumed';
  }

  const past = days.filter((d) => d.forecastDate >= since && d.forecastDate < today
                                  && d.et0Mm != null);
  // Three days to average over — or every day since a watering we know of, when
  // that was only a day or two ago. Without this a field watered two days ago
  // had "no water balance" exactly when it was easiest to compute.
  const needed = Math.min(3, daysBetween(since, today));
  if (!wateredToday && past.length < needed) return null;

  const useOf = (d) => d.et0Mm * (kcOn(plan, crop.kc, d.forecastDate) ?? 0);
  const cropUse = sum(past.map(useOf));
  const rain = sum(past.map((d) => effectiveRain(d.rainMm || 0)));
  const depletion = Math.max(0, cropUse - rain);

  const soil = soilWaterPerM(soilType);
  const p = crop.depletion_fraction_p ?? 0.5;
  const rootM = rootDepthOn(plan, crop, today);
  const readily = p * soil.mmPerM * rootM;

  const next = days.filter((d) => d.forecastDate >= today && d.forecastDate <= addDays(today, 2));
  const nextUse = sum(next.filter((d) => d.et0Mm != null).map(useOf));
  const nextRain = sum(next.map((d) => effectiveRain(d.rainMm || 0)));
  // Watered today there is no past to average, so the rate is the forecast's.
  const dailyUse = (past.length ? cropUse / past.length : nextUse / Math.max(1, next.length)) || 1;

  let decision;
  if (depletion >= 0.7 * readily && nextRain >= 10 && nextRain >= Math.min(depletion, readily / 2)) {
    decision = 'delay';
  } else if (depletion >= readily) {
    decision = 'irrigate';
  } else if (depletion >= 0.7 * readily) {
    decision = 'soon';
  } else {
    decision = 'ok';
  }

  return {
    decision,
    since,
    sinceSource,
    daysCounted: past.length,
    kc: round(kcOn(plan, crop.kc, today), 2),
    cropUseMm: round(cropUse),
    effectiveRainMm: round(rain),
    depletionMm: round(depletion),
    // Unrounded, for carrying the balance forward day by day (weather.irrigation):
    // rounding the start once is half a millimetre wrong on every later day.
    depletionExactMm: round(depletion, 2),
    readilyAvailableMm: round(readily),
    daysUntilNeeded: Math.max(0, Math.floor((readily - depletion) / dailyUse)),
    next3DaysUseMm: round(nextUse),
    next3DaysRainMm: round(nextRain),
    rootDepthM: round(rootM, 2),
    soilWaterMmPerM: soil.mmPerM,
    soilAssumed: soil.assumed,
  };
}

function balanceBasis(wb, cropName) {
  const from = {
    watered_today: 'since it was watered today',
    calendar_irrigation: `since the last watering on the calendar (${wb.since})`,
    sowing: `since sowing on ${wb.since}`,
    assumed: `over the last ${wb.daysCounted} days (assumes the field was last watered on ${wb.since})`,
  }[wb.sinceSource];
  return `${cropName} used ~${wb.cropUseMm} mm ${from}: ET0 × Kc ${wb.kc}; `
    + `effective rain ${wb.effectiveRainMm} mm. The root zone (${wb.rootDepthM} m, `
    + `${wb.soilWaterMmPerM} mm/m${wb.soilAssumed ? ' — soil type assumed' : ''}) can give `
    + `${wb.readilyAvailableMm} mm before stress.`;
}

function irrigationAdvice(wb, plan, cropName, upcoming, today) {
  if (!wb) return null;
  const planned = upcoming.find((a) => a.activity_type === 'irrigation');
  const basis = balanceBasis(wb, cropName);

  switch (wb.decision) {
    case 'irrigate':
      return { id: 'irrigate_now', kind: 'irrigation', severity: 'high',
               title: 'Irrigate now',
               detail: `The root zone is ~${wb.depletionMm} mm short — past what ${cropName} can `
                 + 'lose without stress. Irrigate unless it was watered in the last few days.',
               basis };
    case 'soon':
      return { id: 'irrigate_soon', kind: 'irrigation', severity: 'medium',
               title: `Irrigate within ${Math.max(1, wb.daysUntilNeeded)} day${wb.daysUntilNeeded === 1 ? '' : 's'}`,
               detail: `${wb.depletionMm} of ${wb.readilyAvailableMm} mm of easily available water is used.`,
               basis };
    case 'delay':
      return { id: 'irrigation_delay', kind: 'irrigation', severity: 'medium',
               title: planned
                 ? `Delay the irrigation planned for ${dayLabel(planned.scheduled_date, today)}`
                 : 'Hold irrigation — rain is coming',
               detail: `~${wb.next3DaysRainMm} mm of effective rain is forecast in the next 3 days, `
                 + 'enough to refill most of the root zone. Watering now wastes water and fuel.',
               basis };
    default:
      if (planned && wb.daysUntilNeeded >= 3) {
        return { id: 'irrigation_can_wait', kind: 'irrigation', severity: 'medium',
                 title: `The irrigation planned for ${dayLabel(planned.scheduled_date, today)} can wait`,
                 detail: `The crop still has ~${wb.daysUntilNeeded} days of water in the root zone.`,
                 basis };
      }
      return { id: 'irrigation_ok', kind: 'irrigation', severity: 'info',
               title: 'No irrigation needed yet',
               detail: `About ${wb.daysUntilNeeded} days of water left in the root zone at the current rate.`,
               basis };
  }
}

// ---------------------------------------------------------------------------
// Spraying — by the hour
// ---------------------------------------------------------------------------

/**
 * The longest run of consecutive daylight hours fit to spray, at least two long
 * (a spray round takes time). Safe hours first; caution hours only if no safe
 * run exists.
 *
 * @param hours   [{ hour, windKmh, rainProbabilityPct, rainMm }]
 * @param spray   the thresholds (weather.service SPRAY)
 */
function bestSprayWindow(hours, spray) {
  if (!Array.isArray(hours) || !hours.length) return null;
  const sorted = [...hours].sort((a, b) => a.hour - b.hour);
  const fits = {
    safe: (h) => h.windKmh <= spray.safeWindKmh && h.rainProbabilityPct < spray.cautionRainPct
      && (h.rainMm || 0) < 0.2,
    caution: (h) => h.windKmh <= spray.cautionWindKmh && h.rainProbabilityPct < spray.unsafeRainPct
      && (h.rainMm || 0) < 0.2,
  };

  for (const rating of ['safe', 'caution']) {
    let best = null; let run = [];
    const close = () => {
      if (run.length >= 2 && (!best || run.length > best.length)) best = run;
      run = [];
    };
    for (const h of sorted) {
      if (fits[rating](h) && (!run.length || h.hour === run[run.length - 1].hour + 1)) {
        run.push(h);
      } else {
        close();
        if (fits[rating](h)) run.push(h);
      }
    }
    close();
    if (best) {
      const hh = (n) => `${String(n).padStart(2, '0')}:00`;
      const last = best[best.length - 1].hour;
      // A spray needs dry hours *after* it too, to dry onto the leaf. Rain due
      // within two hours of the window's end does not rule it out, but it is
      // no longer safe without saying so.
      const rainSoonAfter = sorted.some((h) => h.hour > last && h.hour <= last + RAINFAST_HOURS
        && (h.rainProbabilityPct >= spray.unsafeRainPct || (h.rainMm || 0) >= 0.2));
      return {
        rating: rainSoonAfter && rating === 'safe' ? 'caution' : rating,
        from: hh(best[0].hour),
        to: hh(last + 1),
        hours: best.length,
        maxWindKmh: round(Math.max(...best.map((h) => h.windKmh))),
        maxRainProbabilityPct: Math.max(...best.map((h) => h.rainProbabilityPct)),
        rainSoonAfter,
      };
    }
  }
  return null;
}

function sprayAdvice(days, upcoming, today, spray) {
  const ahead = days.filter((d) => d.forecastDate >= today && d.forecastDate <= addDays(today, 4));
  const windowOn = (d) => bestSprayWindow(d.hourly, spray);
  const describeWin = (d, w) => `${dayLabel(d.forecastDate, today)} ${w.from}–${w.to} `
    + `(wind ≤ ${w.maxWindKmh} km/h, rain chance ≤ ${w.maxRainProbabilityPct}%)`;
  const nextSafe = (after) => ahead
    .filter((d) => d.forecastDate >= after)
    .map((d) => ({ d, w: windowOn(d) }))
    .find(({ w }) => w?.rating === 'safe');

  const planned = upcoming.find((a) => a.activity_type === 'pest_control');
  if (planned) {
    const day = ahead.find((d) => d.forecastDate === planned.scheduled_date);
    const w = day && windowOn(day);
    if (w?.rating === 'safe') {
      return { id: 'spray_planned_ok', kind: 'spray', severity: 'medium',
               title: `Spray ${dayLabel(planned.scheduled_date, today)} between ${w.from} and ${w.to}`,
               detail: `"${planned.title}" — outside these hours wind or rain will waste the chemical.`,
               basis: `Hourly forecast: ${describeWin(day, w)}.` };
    }
    const alt = nextSafe(today);
    return { id: 'spray_planned_move', kind: 'spray', severity: 'high',
             title: `No safe spray window ${dayLabel(planned.scheduled_date, today)}`,
             detail: alt
               ? `Move "${planned.title}" to ${describeWin(alt.d, alt.w)}.`
               : `Postpone "${planned.title}" — no calm, dry window in the next 5 days.`,
             basis: 'Safe = wind ≤ 10 km/h and rain chance under 30% for at least 2 hours in a row.' };
  }

  const first = nextSafe(today);
  if (!first) return null;
  return { id: 'spray_window', kind: 'spray', severity: 'info',
           title: `Best spray window: ${dayLabel(first.d.forecastDate, today)} ${first.w.from}–${first.w.to}`,
           detail: 'If spraying is due, use these hours — calm air keeps the chemical on the crop.',
           basis: `Hourly forecast: ${describeWin(first.d, first.w)}.` };
}

// ---------------------------------------------------------------------------
// Temperature stress — the crop's own limits
// ---------------------------------------------------------------------------

const HEAT_ACTION = {
  initial: 'Keep the seedbed moist — heat dries the top layer fast and kills seedlings.',
  development: 'Irrigate in the evening, never at midday, and hold urea until it cools.',
  mid_season: 'Heat during flowering and grain fill cuts yield directly — a light evening '
    + 'irrigation cools the crop.',
  late_season: 'Heat speeds ripening — plan the harvest earlier and skip late irrigation.',
};

const COLD_ACTION = {
  initial: 'Irrigate the evening before — wet soil holds heat — and delay any sowing.',
  development: 'Irrigate the evening before the cold night; no spraying or fertiliser that day.',
  mid_season: 'Cold at flowering damages grain set — irrigate the evening before the cold night.',
  late_season: 'Irrigate lightly the evening before; the grain is mostly set.',
};

function temperatureAdvice(days, crop, cropName, stage, today) {
  const t = crop?.temperature_c;
  if (!t || !STAGE_NAME[stage]) return null;
  const ahead = days.filter((d) => d.forecastDate >= today && d.forecastDate <= addDays(today, 2));

  const hot = ahead.find((d) => d.maxC != null && d.maxC >= t.absolute_max);
  if (hot) {
    return { id: 'heat_stress', kind: 'heat', severity: 'high',
             title: `Heat stress for ${cropName} ${dayLabel(hot.forecastDate, today)}`,
             detail: HEAT_ACTION[stage],
             basis: `Forecast ${Math.round(hot.maxC)} °C; ${cropName} is damaged above `
               + `${t.absolute_max} °C (knowledge base). Stage: ${STAGE_NAME[stage]}.` };
  }
  const cold = ahead.find((d) => d.minC != null && d.minC <= t.absolute_min);
  if (cold) {
    return { id: 'cold_stress', kind: 'cold', severity: 'high',
             title: `Cold damage risk for ${cropName} ${dayLabel(cold.forecastDate, today)}`,
             detail: COLD_ACTION[stage],
             basis: `Forecast low ${Math.round(cold.minC)} °C; ${cropName} is damaged below `
               + `${t.absolute_min} °C (knowledge base).` };
  }
  const warm = ahead.find((d) => d.maxC != null && d.maxC > t.optimum_max + 5);
  if (warm && stage === 'mid_season') {
    return { id: 'heat_watch', kind: 'heat', severity: 'medium',
             title: `Warm for ${cropName} at flowering`,
             detail: HEAT_ACTION.mid_season,
             basis: `Forecast ${Math.round(warm.maxC)} °C against an optimum of up to `
               + `${t.optimum_max} °C.` };
  }
  return null;
}

// ---------------------------------------------------------------------------
// Disease weather
// ---------------------------------------------------------------------------

function diseaseWatch(days, cropId, cropName, stage, today) {
  const rule = DISEASE_WEATHER[cropId];
  if (!rule || !STAGE_NAME[stage]) return null;
  if (rule.stages && !rule.stages.includes(stage)) return null;

  const ahead = days.filter((d) => d.forecastDate >= today && d.forecastDate <= addDays(today, 2));
  const favourable = ahead.filter((d) => {
    const mean = d.meanC ?? (d.minC != null && d.maxC != null ? (d.minC + d.maxC) / 2 : null);
    return d.humidityPct != null && mean != null
      && d.humidityPct >= rule.humidity && mean >= rule.minC && mean <= rule.maxC;
  });
  if (favourable.length < 2) return null;

  return { id: 'disease_watch', kind: 'disease', severity: 'medium',
           title: `Watch for ${rule.disease}`,
           detail: `The coming days favour ${rule.disease} on ${cropName}. Walk the field, and scan `
             + 'any suspicious leaves with Disease Check — early treatment is far cheaper.',
           basis: `${favourable.length} of the next 3 days: humidity ≥ ${rule.humidity}% with a mean `
             + `of ${rule.minC}–${rule.maxC} °C. A weather risk, not a diagnosis.` };
}

// ---------------------------------------------------------------------------
// Field operations on the calendar
// ---------------------------------------------------------------------------

function fieldOpsAdvice(days, upcoming, today) {
  const rainOn = (date) => days.find((d) => d.forecastDate === date)?.rainMm || 0;
  const out = [];
  for (const a of upcoming) {
    const when = dayLabel(a.scheduled_date, today);
    const rain = Math.max(rainOn(a.scheduled_date), rainOn(addDays(a.scheduled_date, 1)));
    if (a.activity_type === 'sowing' && rain >= 10) {
      out.push({ id: `sowing_${a.id}`, kind: 'sowing', severity: 'medium',
                 title: `Delay the sowing planned for ${when}`,
                 detail: 'Heavy rain on fresh seed crusts the soil and rots the seed.',
                 basis: `${rain} mm forecast around ${a.scheduled_date}.` });
    } else if (a.activity_type === 'fertilisation' && rain >= 20) {
      out.push({ id: `fertiliser_${a.id}`, kind: 'fertiliser', severity: 'medium',
                 title: `Hold the fertiliser planned for ${when}`,
                 detail: 'Heavy rain right after application washes urea away — wait until it passes.',
                 basis: `${rain} mm forecast around ${a.scheduled_date}.` });
    } else if (a.activity_type === 'harvest' && rain >= 5) {
      out.push({ id: `harvest_${a.id}`, kind: 'harvest', severity: 'high',
                 title: `Rain around the harvest ${when}`,
                 detail: 'Cut and store mature crop before the rain if you can; wet grain spoils.',
                 basis: `${rain} mm forecast around ${a.scheduled_date}.` });
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// Fillers — always true, always useful
// ---------------------------------------------------------------------------

function outlookAdvice(days, today) {
  const week = days.filter((d) => d.forecastDate >= today);
  if (!week.length) return null;
  const rain = round(sum(week.map((d) => d.rainMm || 0)), 1);
  const highs = week.map((d) => d.maxC).filter((v) => v != null);
  const lows = week.map((d) => d.minC).filter((v) => v != null);
  const wettest = [...week].sort((a, b) => (b.rainMm || 0) - (a.rainMm || 0))[0];
  return { id: 'outlook', kind: 'outlook', severity: 'info',
           title: rain >= 1 ? `${rain} mm of rain in the next ${week.length} days`
             : `Dry for the next ${week.length} days`,
           detail: rain >= 1
             ? `Most on ${dayLabel(wettest.forecastDate, today)} (${wettest.rainMm} mm) — plan field work around it.`
             : 'Plan irrigation by the calendar; no rain will help this week.',
           basis: highs.length
             ? `Days ${Math.round(Math.min(...highs))}–${Math.round(Math.max(...highs))} °C, `
               + `nights ${Math.round(Math.min(...lows))}–${Math.round(Math.max(...lows))} °C.`
             : 'Forecast.' };
}

function recentRainAdvice(days, today) {
  const week = days.filter((d) => d.forecastDate >= addDays(today, -7) && d.forecastDate < today);
  if (week.length < 3) return null;
  const rain = round(sum(week.map((d) => d.rainMm || 0)), 1);
  return { id: 'recent_rain', kind: 'outlook', severity: 'info',
           title: rain >= 1 ? `${rain} mm of rain fell in the last ${week.length} days`
             : `No rain in the last ${week.length} days`,
           detail: rain >= 20 ? 'The soil should still be moist — check before irrigating.'
             : 'Fields depend on irrigation for now.',
           basis: 'Recorded daily rainfall for this parcel.' };
}

/** FR8.4 "must align with the crop calendar": what the calendar has coming up. */
function upcomingAdvice(upcoming, today) {
  if (!upcoming.length) return null;
  const list = upcoming.slice(0, 3)
    .map((a) => `${a.title} (${dayLabel(a.scheduled_date, today)})`).join('; ');
  return { id: 'upcoming', kind: 'stage', severity: 'info',
           title: `Coming up on the calendar: ${upcoming.length} activit${upcoming.length === 1 ? 'y' : 'ies'}`,
           detail: list,
           basis: 'Crop calendar, next 5 days. Weather conflicts are rescheduled automatically.' };
}

function noPlanAdvice(plan, stage) {
  if (plan && stage === 'before_sowing') {
    return { id: 'no_plan', kind: 'stage', severity: 'info',
             title: `${plan.cropName} is not sown yet`,
             detail: `Crop-specific advice starts from sowing on ${plan.sowingDate}.`,
             basis: 'From the crop plan.' };
  }
  if (plan && stage === 'after_harvest') {
    return { id: 'no_plan', kind: 'stage', severity: 'info',
             title: `${plan.cropName} season has ended`,
             detail: 'Mark the plan complete and choose the next crop to get crop-specific advice.',
             basis: `Planned harvest: ${plan.harvestDate}.` };
  }
  return { id: 'no_plan', kind: 'stage', severity: 'info',
           title: 'General advice — no active crop plan',
           detail: 'Accept a crop plan for this parcel to get irrigation, heat and disease advice '
             + 'for its crop and growth stage.',
           basis: 'Crop-specific advice needs the crop and its sowing date.' };
}

function stageAdvice(stage, kc, cropName) {
  if (!STAGE_NAME[stage]) return null;
  const note = {
    initial: 'Water use is low but the roots are shallow — light, frequent irrigation.',
    development: 'Water use is climbing fast as the canopy closes.',
    mid_season: 'Water use is at its peak — this is the stage where water stress costs most yield.',
    late_season: 'Water use is falling — stop irrigating as the crop dries down.',
  }[stage];
  return { id: 'stage', kind: 'stage', severity: 'info',
           title: `${cropName}: ${STAGE_NAME[stage]}`,
           detail: note,
           basis: kc != null ? `FAO-56 crop coefficient today: ${kc}.` : 'From the crop plan.' };
}

// ---------------------------------------------------------------------------
// The advisory
// ---------------------------------------------------------------------------

/**
 * Three to five pieces of advice for one parcel, most urgent first.
 *
 * @param plan    activePlanContext() — null when the parcel has no active plan
 * @param crop    the knowledge-base crop record, or null if it could not be read
 * @param days    stored weather days, past and forecast (toForecast shape + hourly)
 * @param today   'YYYY-MM-DD', Pakistan time
 * @param spray   the spray thresholds
 */
function buildAdvisories({ plan = null, crop = null, soilType = null, days = [], today, spray }) {
  const stageInfo = stageOn(plan, today);
  const stage = stageInfo?.stage ?? null;
  const inSeason = growing(stageInfo);
  const cropName = crop?.name_en || plan?.cropName || 'the crop';
  const upcoming = plan?.upcoming || [];

  const wb = inSeason ? waterBalance({ plan, crop, soilType, days, today }) : null;
  const kc = inSeason ? round(kcOn(plan, crop?.kc, today), 2) : null;

  const candidates = [
    ...(inSeason ? [
      irrigationAdvice(wb, plan, cropName, upcoming, today),
      temperatureAdvice(days, crop, cropName, stage, today),
      diseaseWatch(days, plan.cropId, cropName, stage, today),
    ] : []),
    ...fieldOpsAdvice(days, upcoming, today),
    sprayAdvice(days, upcoming, today, spray),
  ].filter(Boolean);

  candidates.sort((a, b) => SEVERITY_RANK[a.severity] - SEVERITY_RANK[b.severity]);
  const items = candidates.slice(0, MAX_ITEMS);

  // Fill to three with things that are always true and still worth reading.
  const fillers = [
    inSeason ? null : noPlanAdvice(plan, stage),
    outlookAdvice(days, today),
    inSeason ? stageAdvice(stage, kc, cropName) : null,
    upcomingAdvice(upcoming, today),
    recentRainAdvice(days, today),
  ].filter(Boolean);
  for (const f of fillers) {
    if (items.length >= MIN_ITEMS) break;
    if (!items.some((i) => i.id === f.id)) items.push(f);
  }

  return {
    general: !inSeason,
    stage,
    kc,
    waterBalance: wb,
    advisories: items,
  };
}

/**
 * FE-2: the crop- and stage-specific line added to an extreme-weather alert.
 * Null when there is nothing specific to say — the alert's general advice stands.
 */
function protectionFor(eventType, crop, plan, today) {
  const s = stageOn(plan, today);
  if (!growing(s)) return null;
  const name = crop?.name_en || plan.cropName;
  const stage = s.stage;

  switch (eventType) {
    case 'heatwave':
      return `${name} (${STAGE_NAME[stage]}): ${HEAT_ACTION[stage]}`;
    case 'frost':
      return `${name} (${STAGE_NAME[stage]}): ${COLD_ACTION[stage]}`;
    case 'heavy_rain':
      if (stage === 'late_season') return `${name} is near harvest — cut and store mature crop before the rain if you can.`;
      if (stage === 'initial') return `Young ${name} — open the field drains so water does not stand on the seedlings.`;
      return `${name}: skip the irrigation and fertiliser planned for the rain days, and clear the drains.`;
    case 'storm':
    case 'high_wind':
      if (LODGING_CROPS.has(plan.cropId) && (stage === 'mid_season' || stage === 'late_season')) {
        return `${name} can lodge (fall over) at this stage — do not irrigate just before the wind.`;
      }
      return null;
    default:
      return null;
  }
}

module.exports = {
  buildAdvisories, protectionFor, waterBalance, bestSprayWindow, diseaseWatch,
  stageOn, kcOn, rootDepthOn, soilWaterPerM, effectiveRain, daysBetween, addDays, dayLabel,
  balanceBasis, DISEASE_WEATHER, SOIL_WATER, EFFECTIVE_RAIN,
};
