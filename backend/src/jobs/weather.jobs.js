/**
 * Weather polling and alert evaluation (ER28, ER29).
 *
 * The provider is a parameter, not an import, so the tests drive this with a stub
 * and never touch the network. Same reason `now` is injectable.
 *
 * Must be safe to run twice: observations and forecasts upsert on their natural
 * keys, and an alert that already exists for that parcel, event and day is left
 * alone rather than re-raised.
 */
const repo = require('../modules/weather/weather.repository');
const weatherService = require('../modules/weather/weather.service');
const defaultProvider = require('../modules/weather/weather.provider');
const { managersOfParcel } = require('../modules/parcels/parcel.access');
const { query } = require('../config/database');
const notifications = require('../modules/notifications/notification.service');
const riskService = require('../modules/risks/risk.service');
const { protectionFor } = require('../modules/weather/weather.advisory');
const agentTriggers = require('../modules/agents/agents.triggers');

/**
 * ER28: fetch every parcel's weather and store it.
 *
 * One parcel failing does not stop the rest — a provider that rejects one set of
 * coordinates should not cost every other farm its forecast.
 *
 * `cropLoader` reads a crop's knowledge-base record for the alert's crop line;
 * injectable so the tests never call the agro service.
 */
async function pollWeather({
  provider = defaultProvider, now = new Date(), parcelIds = null,
  cropLoader = weatherService.loadCrop,
} = {}) {
  if (!provider.isConfigured()) {
    // Said plainly in the job_runs row rather than failing silently: a farm with
    // no weather data should be traceable to the cause in one look.
    return { polled: 0, skipped: 'weather provider is not configured' };
  }

  // `parcelIds` narrows the run — the tests pass their own, so a stub provider
  // never writes invented weather onto real farms in a shared database.
  const parcels = await repo.parcelsToPoll(parcelIds);
  const result = { parcels: parcels.length, polled: 0, failed: 0, alertsRaised: 0, errors: [] };

  for (const parcel of parcels) {
    try {
      const forecast = await weatherService.refreshParcel(parcel, { provider });

      result.polled += 1;
      result.alertsRaised += await raiseAlertsFor(parcel, forecast, now, { cropLoader });
      // The AI farm agent: rain yesterday over the admin's threshold (never throws).
      await agentTriggers.onHeavyRain(parcel, now);
    } catch (err) {
      result.failed += 1;
      result.errors.push({ parcelId: parcel.id, message: err.message });
    }
  }
  return result;
}

/**
 * Raise whatever the forecast justifies and tell both parties (ER29).
 *
 * `raiseAlert` returns null when the alert already exists, which is what keeps a
 * half-hourly poll from notifying about the same storm forty-eight times.
 */
async function raiseAlertsFor(parcel, forecast, now, { cropLoader = weatherService.loadCrop } = {}) {
  const candidates = weatherService.evaluateAlerts(forecast, { today: now });
  if (!candidates.length) return 0;

  const [{ rows: owner }, managers, plan] = await Promise.all([
    query('SELECT owner_id FROM parcels WHERE id = $1', [parcel.id]),
    managersOfParcel(parcel.id),
    repo.activePlanContext(parcel.id),
  ]);
  const audience = [owner[0]?.owner_id, ...managers].filter(Boolean);
  // FE-2: what this storm means for *this* crop at *this* stage, first in the
  // list so it is also the push notification's body.
  const crop = plan ? await cropLoader(plan.cropId) : null;
  const today = weatherService.karachiDate(now);

  let raised = 0;
  for (const candidate of candidates) {
    const cropLine = plan ? protectionFor(candidate.eventType, crop, plan, today) : null;
    if (cropLine) candidate.recommendations = [cropLine, ...candidate.recommendations];

    const alert = await repo.raiseAlert({ ...candidate, parcelId: parcel.id });
    if (!alert) continue; // already raised for this parcel, event and day

    raised += 1;
    await agentTriggers.onWeatherAlert(parcel, candidate, alert); // the AI farm agent; never throws

    // The Risk Log is the ledger of what the system spotted and what it did
    // about it (FR3.5). Weather is its first producer; satellite and disease
    // write to the same table through the same service.
    //
    // M9 FE-6, the risk agent: a warning or severe alert also becomes a
    // protection task for the parcel's manager - detect, decide, assign, log,
    // with no landowner in the loop. A milder one is logged and notified only.
    const task = weatherService.protectionTask({ ...candidate, headline: alert.headline },
      { parcelName: parcel.name, now });
    const notified = managers.length ? 'both landowner and manager notified' : 'the landowner notified';
    const risk = {
      parcelId: parcel.id,
      source: 'weather',
      riskType: candidate.eventType,
      severity: candidate.severity === 'severe' ? 'critical'
        : candidate.severity === 'warning' ? 'high' : 'medium',
      headline: alert.headline,
      detail: candidate.detail,
      details: { forecastDate: candidate.forecastDate,
                 recommendations: candidate.recommendations },
      // Say what actually happened: with no manager the task exists but nobody was sent.
      actionTaken: !task ? `Alert raised and ${notified}.`
        : managers.length ? `Alert raised, ${notified}, and a protection task assigned to the manager.`
          : `Alert raised and ${notified}; protection task created, but no manager is assigned yet.`,
      // Same key the alert is unique on, so re-polling cannot log it twice.
      dedupeKey: `weather:${candidate.eventType}:${candidate.forecastDate}`,
    };
    await (task ? riskService.recordAndAssign(risk, task) : riskService.record(risk));

    await notifications.notifyMany(audience, 'weather_alert', {
      title: `${parcel.name}: ${alert.headline}`,
      body: candidate.recommendations[0] || null,
      entityType: 'weather_alert',
      entityId: alert.id,
    });
  }
  return raised;
}

// FR8.5 / ER30 — moving calendar activities out of an alert's way — lives in
// plan.jobs.js (rescheduleForWeather), which reads the alerts raised here.

/**
 * FR8.6: keep two years of daily weather per parcel, from the Open-Meteo
 * archive.
 *
 * Incremental: each parcel resumes from its newest archived day, so after the
 * first run this is one small request per parcel. The archive runs a few days
 * behind; those days come back empty, are skipped, and are asked for again next
 * time. One parcel failing does not stop the rest.
 */
async function backfillWeatherHistory({
  provider = defaultProvider, now = new Date(), parcelIds = null,
} = {}) {
  const today = weatherService.karachiDate(now);
  const earliest = weatherService.addDays(today, -weatherService.HISTORY_MAX_DAYS);
  const end = weatherService.addDays(today, -1);

  const parcels = await repo.parcelsToPoll(parcelIds);
  const result = { parcels: parcels.length, fetched: 0, upToDate: 0, removed: 0, days: 0,
                   failed: 0, errors: [] };

  for (const parcel of parcels) {
    try {
      const last = await repo.latestArchivedDay(parcel.id);
      const resume = last ? weatherService.addDays(last, 1) : earliest;
      const start = resume > earliest ? resume : earliest;
      if (start > end) { result.upToDate += 1; continue; }

      const days = await provider.fetchDailyHistory(parcel.lat, parcel.lon, start, end);
      for (const d of days) await repo.upsertArchivedDay(parcel.id, d);
      result.fetched += 1;
      result.days += days.length;
    } catch (err) {
      // 23503: the parcel was deleted while its history was being fetched.
      // Nothing to backfill any more — not a failure.
      if (err.code === '23503') { result.removed += 1; continue; }
      result.failed += 1;
      result.errors.push({ parcelId: parcel.id, message: err.message });
    }
  }
  return result;
}

module.exports = { pollWeather, raiseAlertsFor, backfillWeatherHistory };
