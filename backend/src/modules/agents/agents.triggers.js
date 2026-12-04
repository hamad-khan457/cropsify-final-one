/**
 * What wakes the AI farm agent (docs/AGENT-PLAN.md section 1): one call from
 * each existing job at the moment it finds something, plus the daily review.
 *
 * Every hook is fire-and-record: it queues a run (agents.queue) and returns.
 * None throws and none waits for the model, so a failure here can never break
 * or slow the weather, satellite, task or finance code that called it; with
 * the agent switched off they do nothing at all.
 */
const queue = require('./agents.queue');
const repo = require('./agents.repository');
const settings = require('../settings/settings.service');
const weatherService = require('../weather/weather.service');

const ALERT_SEVERITIES = new Set(['warning', 'severe']);
const PKT_OFFSET_MINUTES = 5 * 60;

async function safely(label, fn) {
  try {
    if (!(await settings.get('ai_agent_enabled'))) return null;
    return await fn();
  } catch (err) {
    console.error('[ai-agent] trigger failed:', label, err.message);
    return null;
  }
}

const fmt = (n, digits = 1) => Number(Number(n).toFixed(digits));

/** A weather alert was raised (poll_weather): warnings and severe ones only. */
function onWeatherAlert(parcel, candidate, alert) {
  return safely('weather_alert', async () => {
    if (!ALERT_SEVERITIES.has(candidate.severity)) return null;
    return queue.trigger({
      parcelId: parcel.id, type: 'weather_alert', key: candidate.eventType,
      reason: `${candidate.severity} ${candidate.eventType.replace('_', ' ')} alert for ${candidate.forecastDate}: `
        + `${alert.headline}`,
      values: { eventType: candidate.eventType, severity: candidate.severity, forecastDate: candidate.forecastDate },
    });
  });
}

/** Yesterday's rain at or above the admin's threshold (poll_weather, after the refresh). */
function onHeavyRain(parcel, now = new Date()) {
  return safely('heavy_rain', async () => {
    const yesterday = weatherService.addDays(weatherService.karachiDate(now), -1);
    const [day] = await repo.agentWeatherDays(parcel.id, yesterday, yesterday);
    const threshold = await settings.get('ai_agent_rain_mm');
    if (!day || day.rain_mm == null || Number(day.rain_mm) < threshold) return null;
    return queue.trigger({
      parcelId: parcel.id, type: 'heavy_rain', now,
      reason: `rain ${fmt(day.rain_mm)} mm recorded yesterday (${yesterday}); the threshold is ${threshold} mm`,
      values: { rainMm: fmt(day.rain_mm), date: yesterday },
    });
  });
}

/** A new stressed zone was logged and assigned (poll_satellite). */
function onSatelliteStress(parcel, scene, zone) {
  return safely('satellite_stress', () => queue.trigger({
    parcelId: parcel.id, type: 'satellite_stress',
    reason: `satellite pass of ${scene.acquired_on}: a ${fmt(zone.areaHa, 2)} ha stressed patch, NDVI `
      + `${fmt(zone.meanNdvi, 2)}, likely ${String(zone.likelyCause || 'unknown').replace(/_/g, ' ')}`,
    values: { zoneNo: zone.zoneNo, areaHa: fmt(zone.areaHa, 2), meanNdvi: fmt(zone.meanNdvi, 2),
              likelyCause: zone.likelyCause || null, sceneDate: scene.acquired_on },
  }));
}

/** A task passed its deadline and the grace period (escalate_overdue_tasks). */
function onTaskOverdue(task, graceHours) {
  return safely('task_overdue', () => queue.trigger({
    parcelId: task.parcel_id, type: 'task_overdue', key: task.id,
    reason: `the task "${String(task.title).slice(0, 120)}" is still ${task.status.replace('_', ' ')}, `
      + `more than ${graceHours} hours past its deadline`,
    values: { status: task.status, graceHours },
  }));
}

/** Approved spending crossed the budget's alert level (finance, on approval). */
function onBudgetThreshold(parcelId, { pct, thresholdPct, season }) {
  return safely('budget_threshold', () => queue.trigger({
    parcelId, type: 'budget_threshold',
    reason: `approved spending reached ${Math.round(pct)}% of the ${season || 'season'} budget `
      + `(alert at ${thresholdPct}%)`,
    values: { pct: Math.round(pct), thresholdPct },
  }));
}

function localHour(now) {
  return Math.floor(((now.getUTCHours() * 60 + now.getUTCMinutes() + PKT_OFFSET_MINUTES) % 1440) / 60);
}

const STAGE_NAME = {
  initial: 'initial', development: 'development', mid_season: 'mid-season', late_season: 'late season',
  before_sowing: 'before sowing', after_harvest: 'after harvest',
};

/**
 * The daily review: from the review hour (Pakistan time), every parcel with a
 * running season gets one review a day. A stage that changed since yesterday
 * rides along as a second trigger of the same run.
 */
async function dailyReview({ now = new Date(), parcelIds = null, force = false } = {}) {
  if (!(await settings.get('ai_agent_enabled'))) return { queued: 0, skipped: 'the AI farm agent is switched off' };
  const hour = await settings.get('ai_agent_review_hour_pkt');
  if (!force && localHour(now) < hour) return { queued: 0, skipped: `before ${hour}:00 PKT` };

  const today = weatherService.karachiDate(now);
  const yesterday = weatherService.addDays(today, -1);
  const parcels = await repo.parcelsWithActivePlan(parcelIds);
  const result = { parcels: parcels.length, queued: 0, stageChanges: 0 };
  for (const parcel of parcels) {
    await safely('daily_review', async () => {
      const [stage, before] = await Promise.all([
        weatherService.cropStageOn(parcel.id, today), weatherService.cropStageOn(parcel.id, yesterday)]);
      if (stage?.stage && before?.stage && stage.stage !== before.stage) {
        const day = stage.startDay != null ? stage.offset - stage.startDay + 1 : null;
        const queued = await queue.trigger({
          parcelId: parcel.id, type: 'stage_change', now,
          reason: `${stage.cropName} moved from ${STAGE_NAME[before.stage] || before.stage} to `
            + `${STAGE_NAME[stage.stage] || stage.stage} today (day ${stage.offset + 1} of the season`
            + `${day ? `, day ${day} of the stage` : ''})`,
          values: { from: before.stage, to: stage.stage, seasonDay: stage.offset + 1 },
        });
        if (queued) result.stageChanges += 1;
      }
      const queued = await queue.trigger({
        parcelId: parcel.id, type: 'daily_review', now,
        reason: `the daily review for ${today}`
          + `${stage?.stage ? ` (${stage.cropName}, ${STAGE_NAME[stage.stage] || stage.stage})` : ''}`,
      });
      if (queued) result.queued += 1;
    });
  }
  return result;
}

module.exports = {
  onWeatherAlert, onHeavyRain, onSatelliteStress, onTaskOverdue, onBudgetThreshold, dailyReview, localHour,
};
