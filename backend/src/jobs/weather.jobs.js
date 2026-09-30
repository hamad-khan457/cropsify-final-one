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

/**
 * ER28: fetch every parcel's weather and store it.
 *
 * One parcel failing does not stop the rest — a provider that rejects one set of
 * coordinates should not cost every other farm its forecast.
 */
async function pollWeather({ provider = defaultProvider, now = new Date() } = {}) {
  if (!provider.isConfigured()) {
    // Said plainly in the job_runs row rather than failing silently: a farm with
    // no weather data should be traceable to a missing key in one look.
    return { polled: 0, skipped: 'OPENWEATHER_API_KEY is not set' };
  }

  const parcels = await repo.parcelsToPoll();
  const result = { parcels: parcels.length, polled: 0, failed: 0, alertsRaised: 0, errors: [] };

  for (const parcel of parcels) {
    try {
      const { current, forecast } = await provider.fetchForPoint(parcel.lat, parcel.lon);

      await repo.upsertObservation(parcel.id, current);
      for (const day of forecast) await repo.upsertForecast(parcel.id, day);

      result.polled += 1;
      result.alertsRaised += await raiseAlertsFor(parcel, forecast, now);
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
async function raiseAlertsFor(parcel, forecast, now) {
  const candidates = weatherService.evaluateAlerts(forecast, { today: now });
  if (!candidates.length) return 0;

  const [{ rows: owner }, managers] = await Promise.all([
    query('SELECT owner_id FROM parcels WHERE id = $1', [parcel.id]),
    managersOfParcel(parcel.id),
  ]);
  const audience = [owner[0]?.owner_id, ...managers].filter(Boolean);

  let raised = 0;
  for (const candidate of candidates) {
    const alert = await repo.raiseAlert({ ...candidate, parcelId: parcel.id });
    if (!alert) continue; // already raised for this parcel, event and day

    raised += 1;

    // The Risk Log is the ledger of what the system spotted and what it did
    // about it (FR3.5). Weather is its first producer; satellite and disease
    // write to the same table through the same service.
    await riskService.record({
      parcelId: parcel.id,
      source: 'weather',
      riskType: candidate.eventType,
      severity: candidate.severity === 'severe' ? 'critical'
        : candidate.severity === 'warning' ? 'high' : 'medium',
      headline: alert.headline,
      detail: candidate.detail,
      details: { forecastDate: candidate.forecastDate,
                 recommendations: candidate.recommendations },
      actionTaken: 'Alert raised and both landowner and manager notified.',
      // Same key the alert is unique on, so re-polling cannot log it twice.
      dedupeKey: `weather:${candidate.eventType}:${candidate.forecastDate}`,
    });

    await notifications.notifyMany(audience, 'weather_alert', {
      title: `${parcel.name}: ${alert.headline}`,
      body: candidate.recommendations[0] || null,
      entityType: 'weather_alert',
      entityId: alert.id,
    });
  }
  return raised;
}

// PHASE 6 HOOK — FR8.5 / ER30: once seasonal_plans and plan_activities exist,
// an activity scheduled inside an alert window is rescheduled to the next
// suitable day and both parties are told. The alert side is built; the calendar
// it would move is not, so there is deliberately nothing here yet rather than a
// half-implementation that silently does nothing.

module.exports = { pollWeather, raiseAlertsFor };
