/**
 * Turns an accepted crop recommendation into a dated season.
 *
 * Pure: dates in, activities out. No database, no network. The arithmetic here —
 * which fortnight a sowing window opens in, how a Rabi season crosses the new
 * year, how many irrigations 550 mm of water implies — is the part most likely to
 * be subtly wrong, and it deserves to be testable on its own.
 *
 * Everything is derived from the recommendation's own snapshot, so a plan can
 * always be explained from what the landowner was shown.
 */

/** FAO-56 stages, in order. `crops.stage_days` is keyed by these. */
const STAGES = ['initial', 'development', 'mid_season', 'late_season'];

/**
 * Roughly one irrigation per this much of the crop's water requirement. A coarse
 * rule, but it puts a realistic number of waterings on the calendar instead of a
 * single line saying "irrigate as needed", which is what the farmer already knew.
 */
const MM_PER_IRRIGATION = 75;
const MIN_IRRIGATIONS = 3;
const MAX_IRRIGATIONS = 14;

/** No irrigation in the last stretch before harvest — the field has to dry out. */
const DRY_DOWN_DAYS = 14;
/** Nor in the first days after sowing beyond the initial watering-in. */
const FIRST_IRRIGATION_DAY = 18;

const DAY_MS = 24 * 60 * 60 * 1000;

const addDays = (date, days) => new Date(date.getTime() + days * DAY_MS);
const iso = (date) => date.toISOString().slice(0, 10);

/** Calendar fortnights are 1 (from the 1st) or 2 (from the 16th). */
const fortnightDay = (fortnight) => (fortnight === 2 ? 16 : 1);

/** Last day of a fortnight: the 15th, or the end of the month. */
function fortnightEndDay(year, month, fortnight) {
  if (fortnight === 1) return 15;
  return new Date(Date.UTC(year, month, 0)).getUTCDate();
}

/**
 * When the sowing window for this calendar entry opens and closes, relative to a
 * reference date.
 *
 * Rabi is sown around the turn of the year — November to December, sometimes into
 * January — so an end month lower than the start month means the window runs into
 * the following year, not backwards through this one.
 */
function sowingWindow(calendar, today) {
  const year = today.getUTCFullYear();
  const startMonth = calendar.sowing_start_month;
  const endMonth = calendar.sowing_end_month;
  const crossesYear = endMonth < startMonth;

  const build = (baseYear) => {
    const start = new Date(Date.UTC(
      baseYear, startMonth - 1, fortnightDay(calendar.sowing_start_fortnight)));
    const endYear = crossesYear ? baseYear + 1 : baseYear;
    const end = new Date(Date.UTC(
      endYear, endMonth - 1, fortnightEndDay(endYear, endMonth, calendar.sowing_end_fortnight)));
    return { start, end };
  };

  // Check last year's too: in January, a November-to-January window is still open
  // and belongs to the season that started last November.
  const previous = build(year - 1);
  if (today <= previous.end) return { ...previous, missed: false };

  const current = build(year);
  if (today <= current.end) return { ...current, missed: false };

  // Every window for this season has closed. Roll forward, but say so — the
  // caller has to know it is planning a season away, not next week.
  return { ...build(year + 1), missed: true };
}

/**
 * The calendar as this module reads it: flat `sowing_start_month`, … fields.
 *
 * The agro service sends a calendar entry nested — `sowing: { start: { month,
 * fortnight }, end, label }` — and that is what a recommendation snapshot holds.
 * Reading only the flat form meant every real plan fell through to NO_CALENDAR
 * and started from today, ignoring the PMD sowing window. Both shapes are read;
 * a flat one (older snapshots, tests) passes through unchanged.
 */
function normaliseCalendar(calendar) {
  if (!calendar || typeof calendar !== 'object') return null;
  if (calendar.sowing_start_month) return calendar;
  const { sowing, harvest } = calendar;
  if (!sowing?.start?.month || !sowing?.end?.month) return calendar;
  return {
    ...calendar,
    sowing_start_month: sowing.start.month,
    sowing_start_fortnight: sowing.start.fortnight || 1,
    sowing_end_month: sowing.end.month,
    sowing_end_fortnight: sowing.end.fortnight || 2,
    sowing_label: sowing.label,
    ...(harvest?.start?.month ? {
      harvest_start_month: harvest.start.month,
      harvest_start_fortnight: harvest.start.fortnight || 1,
      harvest_end_month: harvest.end?.month,
      harvest_end_fortnight: harvest.end?.fortnight || 2,
      harvest_label: harvest.label,
    } : {}),
  };
}

/**
 * A crop template worth following: the agro service's shape, with at least one
 * step. Anything else — a missing template, or an error body — is ignored and the
 * generic schedule is used.
 */
function usableTemplate(template) {
  return Boolean(template && Array.isArray(template.activities) && template.activities.length
    && Number(template.reference_season_days) > 0
    && template.activities.every((a) => a && typeof a.activity_type === 'string'
      && typeof a.title === 'string' && Number.isFinite(Number(a.day))));
}

/**
 * Choose the sowing date.
 *
 * Inside the window, today. Before it, the day it opens. After it — which can
 * only happen for a plan accepted late — the next window, with a warning, because
 * silently planning a season eleven months out would look like a bug.
 */
function chooseSowingDate(calendar, today) {
  const warnings = [];
  if (!calendar || !calendar.sowing_start_month) {
    warnings.push({
      code: 'NO_CALENDAR',
      message: 'No sowing calendar for this crop and province — the plan starts from today.',
    });
    return { sowingDate: today, warnings };
  }

  const window = sowingWindow(calendar, today);

  if (window.missed) {
    warnings.push({
      code: 'WINDOW_PASSED',
      message: `The ${calendar.sowing_label || 'sowing'} window has closed for this season. `
        + `The plan is laid out for the next one, starting ${iso(window.start)}.`,
    });
    return { sowingDate: window.start, warnings };
  }
  // Inside the window, start now; ahead of it, start the day it opens.
  return { sowingDate: today <= window.start ? window.start : today, warnings };
}

/**
 * Typical value from a {min, typical, max} block.
 *
 * With no stated typical, the midpoint — not the max. Water requirement is the
 * case that matters: taking the top of the range would schedule a season's worth
 * of irrigation for the wettest plausible year every time.
 */
function typical(block, fallback) {
  if (typeof block === 'number') return block;
  if (block && typeof block === 'object') {
    if (block.typical !== undefined && block.typical !== null) return block.typical;
    if (block.min !== undefined && block.max !== undefined) return (block.min + block.max) / 2;
    return block.max ?? block.min ?? fallback;
  }
  return fallback;
}

/**
 * Stage boundaries as day offsets from sowing.
 *
 * Where stage_days is missing, the total growing period is split on FAO's rough
 * proportions rather than refused — a plan with approximate stages beats no plan,
 * and the approximation is recorded in the warnings.
 */
function stageBoundaries(crop, totalDays) {
  const stageDays = crop.stage_days || {};
  const warnings = [];

  let days = STAGES.map((stage) => typical(stageDays[stage], null));
  if (days.some((d) => d === null || d <= 0)) {
    warnings.push({
      code: 'ESTIMATED_STAGES',
      message: 'Growth-stage lengths are missing for this crop; the season is divided '
        + 'on standard proportions instead.',
    });
    days = [0.15, 0.25, 0.40, 0.20].map((share) => Math.round(totalDays * share));
  }

  const boundaries = [];
  let cursor = 0;
  STAGES.forEach((stage, i) => {
    boundaries.push({ stage, startDay: cursor, endDay: cursor + days[i] });
    cursor += days[i];
  });
  return { boundaries, stageTotal: cursor, warnings };
}

/** Which stage a day offset falls in. */
function stageFor(boundaries, day) {
  const hit = boundaries.find((b) => day >= b.startDay && day < b.endDay);
  return hit ? hit.stage : boundaries[boundaries.length - 1].stage;
}

/**
 * Build the season.
 *
 * @param {object} recommendation one entry from the stored result.recommendations
 * @param {object} crop           stage_days / water_requirement_mm for that crop
 * @param {object} options        { areaAcres, today, template }
 *   template: the crop's own season steps for this province from the agro service
 *   (GET /crops/:id/activities). Followed in place of the generic schedule when it
 *   has steps; null, or anything without them, keeps the generic one.
 * @returns {{sowingDate, harvestDate, totalDays, activities, warnings, generatedFrom}}
 */
function generatePlan(recommendation, crop = {},
  { areaAcres = null, today = new Date(), template = null } = {}) {
  // Normalise to UTC midnight: a plan is a sequence of dates, and carrying a time
  // of day through the arithmetic makes activities drift across a day boundary.
  const start = new Date(Date.UTC(
    today.getUTCFullYear(), today.getUTCMonth(), today.getUTCDate()));

  const calendar = normaliseCalendar(recommendation.calendar);
  const { sowingDate, warnings: dateWarnings } = chooseSowingDate(calendar, start);

  const totalDays = typical(
    recommendation.total_growing_period_days ?? crop.total_growing_period_days, 120);

  const { boundaries, stageTotal, warnings: stageWarnings } = stageBoundaries(crop, totalDays);
  // Stage lengths and the headline growing period come from different fields and
  // need not agree; the stages are what the schedule is actually built on.
  const seasonDays = Math.max(stageTotal, 30);

  const warnings = [...dateWarnings, ...stageWarnings];
  const activities = [];
  const add = (dayOffset, activity) => {
    const day = Math.min(Math.max(0, Math.round(dayOffset)), seasonDays);
    activities.push({
      ...activity,
      dayOffset: day,
      stage: activity.stage || stageFor(boundaries, day),
      scheduledDate: iso(addDays(sowingDate, day)),
      seq: activities.length,
    });
  };

  const perAcre = areaAcres ? ` across ${areaAcres} acres` : '';
  const waterMm = typical(recommendation.water_requirement_mm ?? crop.water_requirement_mm, null)
    ?? (recommendation.water_requirement_mm?.max ?? 400);

  const guide = usableTemplate(template) ? template : null;
  // Another province's guide, lent because this one has none yet: the steps say
  // whose advice they are, and the plan says why.
  const borrowedFrom = guide?.fallback_for ? guide.province : null;
  if (borrowedFrom) {
    warnings.push({
      code: 'GUIDE_FROM_OTHER_PROVINCE',
      message: `There is no ${guide.fallback_for} department guide for this crop yet, so the steps `
        + `follow ${borrowedFrom} guidance; the sowing and harvest windows are still `
        + `${guide.fallback_for}'s. Check doses with your local agriculture officer.`,
    });
  }
  let count;
  if (guide) {
    count = templateActivities(add, guide, { seasonDays, calendar, areaAcres });
  } else {
    count = genericActivities(add, { recommendation, calendar, boundaries, seasonDays, waterMm, perAcre });
  }

  // Ordered by date. A guide's steps keep their written order within a day (urea
  // after the irrigation it goes with); the generic schedule puts sowing ahead of
  // the fertiliser that shares its day.
  const ORDER = { sowing: 0, fertilisation: 1, irrigation: 2, weeding: 3,
                  pest_control: 4, harvest: 5 };
  activities.sort((a, b) => (a.dayOffset - b.dayOffset)
    || (guide ? a.seq - b.seq : (ORDER[a.activityType] - ORDER[b.activityType])));
  activities.forEach((a, i) => { a.sortOrder = i; delete a.seq; });

  return {
    sowingDate: iso(sowingDate),
    harvestDate: iso(addDays(sowingDate, seasonDays)),
    totalDays: seasonDays,
    activities,
    warnings,
    generatedFrom: {
      cropId: recommendation.crop_id,
      season: recommendation.season,
      calendar,
      stageBoundaries: boundaries,
      waterRequirementMm: waterMm,
      irrigations: count,
      areaAcres,
      // Which schedule the activities came from, so a plan can always say why it
      // asks for what it asks for.
      schedule: guide ? 'crop_guide' : 'generic',
      template: guide ? { id: guide.id, title: guide.title, source: guide.source,
                          confidence: guide.confidence, basedOnProvince: borrowedFrom } : null,
    },
  };
}

/**
 * The crop guide's steps. 'sowing'-anchored days are kept as written; 'season'
 * ones scale with this plan's season length, because booting or the milk stage
 * comes later in a longer season while crown-root irrigation does not.
 *
 * @returns {number} how many irrigations the guide schedules
 */
function templateActivities(add, guide, { seasonDays, calendar, areaAcres }) {
  const scale = seasonDays / Number(guide.reference_season_days);
  for (const step of guide.activities) {
    const day = step.anchor === 'season' ? Number(step.day) * scale : Number(step.day);
    const extra = [];
    if (step.activity_type === 'sowing') {
      if (calendar?.sowing_label) extra.push(`Recommended window: ${calendar.sowing_label}.`);
      if (areaAcres) extra.push(`Sow across ${areaAcres} acres.`);
    }
    if (step.activity_type === 'harvest' && calendar?.harvest_label) {
      extra.push(`Expected window: ${calendar.harvest_label}.`);
    }
    // A step the guide marks low-confidence says so where the farmer reads it.
    const caveat = (guide.fallback_for ? `Based on ${guide.province} guidance. ` : '')
      + (step.confidence === 'low' ? 'General advice, not from the department guide. ' : '');
    add(day, {
      activityType: step.activity_type,
      title: step.title,
      details: [`${caveat}${step.details}`, ...extra, step.source ? `Source: ${step.source}.` : '']
        .filter(Boolean).join(' '),
      stage: step.stage,
    });
  }
  return guide.activities.filter((a) => a.activity_type === 'irrigation').length;
}

/**
 * The schedule for a crop with no guide yet: the same pattern for every crop,
 * stretched to its stage lengths.
 *
 * @returns {number} how many regular irrigations it schedules
 */
function genericActivities(add, { recommendation, calendar, boundaries, seasonDays, waterMm, perAcre }) {

  // ── Sowing ────────────────────────────────────────────────────────────────
  add(0, {
    activityType: 'sowing',
    title: `Sow ${recommendation.crop_name}`,
    details: `Sow${perAcre}. ${calendar?.sowing_label
      ? `Recommended window: ${calendar.sowing_label}.` : ''}`.trim(),
    stage: 'initial',
  });

  // ── Fertiliser: basal, then at each of the first two stage transitions ─────
  add(0, {
    activityType: 'fertilisation',
    title: 'Basal fertiliser at sowing',
    details: `Apply the basal dose with sowing${perAcre}.`,
    stage: 'initial',
  });
  const transitions = boundaries.slice(1, 3);
  transitions.forEach((boundary, i) => {
    add(boundary.startDay, {
      activityType: 'fertilisation',
      title: `Top-dress fertiliser (${i + 1}${i === 0 ? 'st' : 'nd'})`,
      details: `${boundary.stage.replace('_', ' ')} stage begins — apply the top dressing.`,
      stage: boundary.stage,
    });
  });

  // ── Irrigation ────────────────────────────────────────────────────────────
  const count = Math.min(MAX_IRRIGATIONS,
    Math.max(MIN_IRRIGATIONS, Math.round(waterMm / MM_PER_IRRIGATION)));

  // Watering-in is separate: it goes with sowing, not on the regular cycle.
  add(1, {
    activityType: 'irrigation',
    title: 'Watering-in after sowing',
    details: 'First irrigation to settle the seedbed.',
    stage: 'initial',
  });

  const firstDay = Math.min(FIRST_IRRIGATION_DAY, Math.floor(seasonDays / 4));
  const lastDay = Math.max(firstDay + 1, seasonDays - DRY_DOWN_DAYS);
  const gap = count > 1 ? (lastDay - firstDay) / (count - 1) : 0;
  for (let i = 0; i < count; i += 1) {
    const day = firstDay + gap * i;
    add(day, {
      activityType: 'irrigation',
      title: `Irrigation ${i + 1} of ${count}`,
      details: `Around ${Math.round(waterMm / count)} mm.`,
    });
  }

  // ── Weeding, early in the season while it still matters ───────────────────
  const developmentStart = boundaries[1].startDay;
  add(Math.round(developmentStart * 0.6), {
    activityType: 'weeding',
    title: 'First weeding',
    details: 'Weed before the canopy closes, while it is still worth doing.',
  });
  add(developmentStart + Math.round((boundaries[1].endDay - developmentStart) * 0.5), {
    activityType: 'weeding',
    title: 'Second weeding',
    details: 'Check and clear before the crop shades the rows.',
  });

  // ── Pest scouting at the two points where damage usually shows ────────────
  const midStart = boundaries[2].startDay;
  add(midStart, {
    activityType: 'pest_control',
    title: 'Pest and disease scouting',
    details: 'Walk the field at the start of the main growth stage. '
      + 'Photograph anything unusual for a diagnosis.',
  });
  add(midStart + Math.round((boundaries[2].endDay - midStart) * 0.5), {
    activityType: 'pest_control',
    title: 'Mid-season scouting',
    details: 'Second inspection through the main growth stage.',
  });

  // ── Harvest ───────────────────────────────────────────────────────────────
  add(seasonDays, {
    activityType: 'harvest',
    title: `Harvest ${recommendation.crop_name}`,
    details: `${calendar?.harvest_label
      ? `Expected window: ${calendar.harvest_label}.` : 'Harvest when the crop is ready.'}`,
    stage: 'late_season',
  });

  return count;
}

module.exports = {
  generatePlan, sowingWindow, chooseSowingDate, stageBoundaries, normaliseCalendar,
  STAGES, MM_PER_IRRIGATION, DRY_DOWN_DAYS,
};
