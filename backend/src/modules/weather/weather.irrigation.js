/**
 * The irrigation plan (M1 FE-9): when this parcel next needs water, how much,
 * and what that means for the waterings already on the calendar.
 *
 * Pure, like weather.advisory: the season, the crop's record, stored weather
 * days and the latest satellite pass go in; a seven-day schedule comes out.
 *
 * It is the advisory's water balance (FAO-56: ET0 × Kc against p × soil water ×
 * roots) carried forward through the forecast one day at a time. Each forecast
 * day the root zone loses the crop's use and gains effective rain; on the day
 * it crosses the readily available water the plan says irrigate, and the
 * amount is what refills it. The advisory answers "today?"; this answers "when?".
 *
 * Declared here, once, because someone will want to argue with them:
 *   - application efficiency by method (how much of the water pumped or let
 *     in reaches the roots)
 *   - when to stop watering before harvest
 *   - how canopy moisture (NDMI) from the satellite is read
 */

const {
  waterBalance, stageOn, kcOn, rootDepthOn, soilWaterPerM, effectiveRain, daysBetween,
  addDays, dayLabel, balanceBasis,
} = require('./weather.advisory');

const SQ_METRES_PER_ACRE = 4046.8564224;
const MM_PER_INCH = 25.4;
const PLAN_DAYS = 7;

/**
 * Share of applied water that reaches the root zone — FAO Irrigation Water
 * Management Training Manual 4, typical field application efficiencies. A canal
 * or tubewell field in Pakistan is flood/basin watered, so both are surface.
 */
const APPLICATION_EFFICIENCY = {
  surface: 0.6,
  sprinkler: 0.75,
  drip: 0.9,
};
const METHOD_BY_SOURCE = {
  canal: 'surface', tubewell: 'surface', other: 'surface',
  sprinkler: 'sprinkler', drip: 'drip',
};
/** A parcel recorded as rainwater-only cannot be irrigated; the plan says when it runs short. */
const RAINFED = 'rainwater';

/**
 * Stop irrigating this close to harvest: a ripening crop gains nothing from
 * water, which delays drying and invites lodging. The common extension rule for
 * cereals (last watering at the dough stage, two to three weeks out), applied
 * to every crop — coarse, and stated in the basis.
 */
const FINAL_IRRIGATION_DAYS_BEFORE_HARVEST = 14;

/**
 * Rain that makes watering pointless: on the day or the next, at least this much
 * effective rain, and at least half of what the root zone is short.
 * Mirrors the advisory's 'delay' rule so the two never disagree.
 */
const RAIN_HOLD_MIN_MM = 10;

/** Above this share of the readily available water used, the plan says "watch". */
const WATCH_SHARE = 0.7;

/**
 * Reading the satellite's canopy moisture (NDMI). Below 0 is the satellite
 * service's own water-stress line (ml/satellite-service rules.py); above 0.2 is
 * the usual "adequate canopy water" band. Under NDVI 0.2 there is too little
 * canopy for NDMI to mean anything — it is reading soil.
 */
const NDMI = { dry: 0.0, moist: 0.2, minCanopyNdvi: 0.2, maxAgeDays: 10 };

const round = (v, dp = 0) => (v == null ? null : Math.round(v * 10 ** dp) / 10 ** dp);

/** How much to put on: net (what the roots need) → gross (what to let in) → volume. */
function amount(netMm, method, areaAcres) {
  const efficiency = APPLICATION_EFFICIENCY[method] ?? APPLICATION_EFFICIENCY.surface;
  const grossMm = netMm / efficiency;
  return {
    netMm: round(netMm),
    grossMm: round(grossMm),
    grossInches: round(grossMm / MM_PER_INCH, 1),
    volumeM3: areaAcres > 0 ? round((grossMm / 1000) * areaAcres * SQ_METRES_PER_ACRE) : null,
  };
}

/** What the latest usable satellite pass says about canopy water, and whether it agrees. */
function satelliteCheck(scene, decision, today) {
  if (!scene) return null;
  const ageDays = daysBetween(scene.acquiredOn, today);
  const base = { acquiredOn: scene.acquiredOn, ndmi: round(scene.ndmiMean, 2), ageDays };
  if (scene.ndmiMean == null) return null;
  if (ageDays > NDMI.maxAgeDays) {
    return { ...base, reading: 'old', agrees: null,
             note: `The last clear satellite pass was ${ageDays} days ago — too old to check this against.` };
  }
  if (scene.ndviMean != null && scene.ndviMean < NDMI.minCanopyNdvi) {
    return { ...base, reading: 'bare', agrees: null,
             note: `Too little canopy on ${scene.acquiredOn} (NDVI ${round(scene.ndviMean, 2)}) `
               + 'for the satellite to read crop moisture.' };
  }
  const reading = scene.ndmiMean < NDMI.dry ? 'dry' : scene.ndmiMean < NDMI.moist ? 'moderate' : 'moist';
  const short = decision === 'irrigate' || decision === 'soon';
  let agrees = true;
  let note;
  if (reading === 'dry' && !short) {
    agrees = false;
    note = `The satellite saw a dry canopy on ${scene.acquiredOn} (NDMI ${base.ndmi}), but the water `
      + 'balance says the root zone is fine. Walk the field: a watering on the calendar may not have '
      + 'reached it, or the crop may be stressed by something other than water.';
  } else if (reading === 'moist' && decision === 'irrigate') {
    agrees = false;
    note = `The satellite saw a well-watered canopy on ${scene.acquiredOn} (NDMI ${base.ndmi}). `
      + 'The balance may be counting from a missed watering date — check the soil before irrigating.';
  } else {
    note = `Satellite canopy moisture on ${scene.acquiredOn}: ${reading} (NDMI ${base.ndmi}).`;
  }
  return { ...base, reading, agrees, note };
}

/**
 * @param plan   weather.repository activePlanContext (with irrigations,
 *               irrigationSource, areaAcres, wateredToday)
 * @param crop   the crop's knowledge-base record (kc, depletion_fraction_p, rooting_depth_m)
 * @param days   stored days, past and forecast (toForecast shape)
 * @param scene  latest usable satellite pass { acquiredOn, ndmiMean, ndviMean } or null
 * @param today  'YYYY-MM-DD', Pakistan time
 */
function irrigationPlan({ plan = null, crop = null, days = [], scene = null, today }) {
  const empty = (status, message) => ({ status, message, days: [], next: null, calendar: [] });

  if (!plan) {
    return empty('no_plan', 'There is no active season on this parcel. Irrigation planning needs the '
      + 'crop and its sowing date — accept a crop plan first.');
  }
  const stageToday = stageOn(plan, today);
  if (!stageToday || ['before_sowing', 'after_harvest'].includes(stageToday.stage)) {
    return empty('not_growing', stageToday?.stage === 'before_sowing'
      ? `${plan.cropName} is not sown yet (planned ${plan.sowingDate}). The plan starts at sowing.`
      : `${plan.cropName} is past its harvest date, so there is nothing to irrigate.`);
  }
  if (!crop?.kc) {
    return empty('no_crop_data', `The crop figures for ${plan.cropName} could not be read, so its `
      + 'water use cannot be worked out. Try again shortly.');
  }

  const wb = waterBalance({ plan, crop, soilType: plan.soilType, days, today });
  if (!wb) {
    return empty('no_weather', 'Fewer than three days of weather are recorded for this parcel, so '
      + 'there is no water balance yet. It fills in as the weather is polled.');
  }

  const source = plan.irrigationSource || null;
  const rainfed = source === RAINFED;
  const method = METHOD_BY_SOURCE[source] || 'surface';
  const soil = soilWaterPerM(plan.soilType);
  const p = crop.depletion_fraction_p ?? 0.5;
  const lastWateringDay = plan.harvestDate
    ? addDays(plan.harvestDate, -FINAL_IRRIGATION_DAYS_BEFORE_HARVEST) : null;

  const byDate = new Map(days.map((d) => [d.forecastDate, d]));
  const out = [];
  let depletion = wb.depletionExactMm;

  for (let i = 0; i < PLAN_DAYS; i += 1) {
    const date = addDays(today, i);
    const day = byDate.get(date);
    if (!day) break;
    const kc = kcOn(plan, crop.kc, date);
    const rootM = rootDepthOn(plan, crop, date);
    const readily = p * soil.mmPerM * rootM;
    const total = soil.mmPerM * rootM;
    const rainMm = day.rainMm || 0;
    const eff = effectiveRain(rainMm);
    const effNext = effectiveRain(byDate.get(addDays(date, 1))?.rainMm || 0);
    const cropUse = kc == null || day.et0Mm == null ? null : day.et0Mm * kc;

    const start = depletion;
    let action;
    let reason;
    let water = null;
    if (kc == null) {
      action = 'none';
      reason = 'After harvest.';
    } else if (lastWateringDay && date > lastWateringDay) {
      action = 'none';
      reason = `Within ${FINAL_IRRIGATION_DAYS_BEFORE_HARVEST} days of harvest — the ripening crop `
        + 'gains nothing from more water.';
    } else if (start >= readily) {
      if (eff + effNext >= RAIN_HOLD_MIN_MM && eff + effNext >= Math.min(start, readily / 2)) {
        action = 'hold_for_rain';
        reason = `${round(eff + effNext)} mm of effective rain is forecast today and tomorrow — `
          + 'enough to refill most of the root zone.';
      } else if (rainfed) {
        action = 'short';
        reason = `The root zone is ~${round(start)} mm short and no rain is coming. This parcel is `
          + 'recorded as rainfed, so expect stress until it rains.';
      } else {
        action = 'irrigate';
        water = amount(start, method, plan.areaAcres);
        reason = `The root zone is ~${round(start)} mm short — past the ${round(readily)} mm `
          + `${plan.cropName} can lose without stress.`;
        depletion = 0;
      }
    } else if (start >= WATCH_SHARE * readily) {
      action = 'watch';
      reason = `${round(start)} of ${round(readily)} mm of easily available water used.`;
    } else {
      action = 'none';
      reason = `${round(readily - start)} mm of easily available water left.`;
    }

    if (cropUse != null) depletion = Math.min(total, Math.max(0, depletion + cropUse - eff));
    out.push({
      date,
      label: dayLabel(date, today),
      action,
      reason,
      depletionMm: round(start),
      readilyAvailableMm: round(readily),
      cropUseMm: round(cropUse, 1),
      rainMm: round(rainMm, 1),
      effectiveRainMm: round(eff, 1),
      water,
    });
  }

  const nextDay = out.find((d) => d.action === 'irrigate') || null;
  const next = nextDay ? { date: nextDay.date, label: nextDay.label, ...nextDay.water,
                           reason: nextDay.reason } : null;

  // The calendar's waterings, set against the balance. A past one still pending
  // is counted as done by the balance (weather.repository) — say so, so a
  // watering that did not happen gets marked skipped and the count corrected.
  const calendar = (plan.irrigations || []).map((a) => {
    const base = { activityId: a.id, title: a.title, scheduledDate: a.scheduled_date,
                   status: a.status, taskId: a.task_id };
    if (a.scheduled_date < today) {
      return { ...base, verdict: 'confirm',
               reason: 'Counted as done. If it did not happen, mark it skipped so the plan is right.' };
    }
    if (next && a.scheduled_date === next.date) {
      return { ...base, verdict: 'keep', reason: 'Matches the water balance.' };
    }
    if (next) {
      const earlier = a.scheduled_date > next.date;
      return { ...base, verdict: 'move', suggestedDate: next.date,
               reason: earlier
                 ? `The root zone runs short on ${next.label}, before this watering — bring it forward.`
                 : `The crop still has water until ${next.label} — this watering can wait until then.` };
    }
    const lastDay = out[out.length - 1];
    return { ...base, verdict: 'later',
             reason: lastDay
               ? `The crop has enough water past ${lastDay.label}; this watering can wait.`
               : 'No forecast to plan against yet.' };
  });

  const limitations = [];
  if (wb.sinceSource === 'assumed') {
    limitations.push(`No watering is on the calendar for the last three weeks, so the plan assumes `
      + `the field was last watered on ${wb.since}. Record waterings to make it exact.`);
  }
  if (soil.assumed) limitations.push('Soil type not set — a medium loam is assumed.');
  if (!source) limitations.push('Water source not set — surface (flood) watering is assumed for the amounts.');
  if (!(plan.areaAcres > 0)) limitations.push('Parcel area unknown — amounts are given per area, not as a volume.');
  if (out.length < PLAN_DAYS) limitations.push(`Only ${out.length} forecast day(s) are stored.`);
  if (source === 'canal') {
    limitations.push('Canal water comes by turn (warabandi). The plan shows when the crop needs it; '
      + 'take the nearest turn.');
  }

  return {
    status: 'ok',
    message: null,
    crop: plan.cropName,
    stage: stageToday.stage,
    kc: wb.kc,
    rainfed,
    method,
    efficiency: APPLICATION_EFFICIENCY[method],
    areaAcres: plan.areaAcres ?? null,
    balance: wb,
    basis: balanceBasis(wb, plan.cropName),
    days: out,
    next,
    calendar,
    satellite: satelliteCheck(scene, wb.decision, today),
    limitations,
  };
}

module.exports = {
  irrigationPlan, amount, satelliteCheck,
  APPLICATION_EFFICIENCY, FINAL_IRRIGATION_DAYS_BEFORE_HARVEST, NDMI,
};
