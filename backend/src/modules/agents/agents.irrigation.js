/**
 * Agent 2 — irrigation (SRS M8 FE-5 "sends adaptive recommendations such as
 * delaying irrigation", M1 FE-9, BO-3, BO-9).
 *
 * The irrigation plan (weather.irrigation, FAO-56 water balance through the
 * forecast) already knew the day each parcel's root zone runs short — but only
 * for someone who opened the screen and pressed "schedule". This agent does
 * that every day, for every running season, with the same rules the button
 * uses (weather.service.scheduleIrrigationFor):
 *
 *  - the date is one the plan chose and the amount is recomputed there;
 *  - the calendar's own nearby watering is moved rather than a second added,
 *    and a watering that already has a task keeps it (its due date moves);
 *  - it acts only when the shortfall is within LOOKAHEAD_DAYS — further out the
 *    forecast is too weak to send anyone, and tomorrow's run will see it;
 *  - never on a rainfed parcel (nothing to irrigate with), and never when the
 *    plan holds for rain — it simply has no "irrigate" day then;
 *  - never when the satellite saw a well-watered canopy on a day the balance
 *    says irrigate: the balance may be counting from a watering that was missed.
 *    That disagreement is logged and told to the manager instead, once per date.
 *
 * Safe to run twice: scheduling finds the same watering and its task again.
 */
const repo = require('./agents.repository');
const riskService = require('../risks/risk.service');
const weatherService = require('../weather/weather.service');
const notifications = require('../notifications/notification.service');
const { managersOfParcel } = require('../parcels/parcel.access');

/** Act on a shortfall due today, tomorrow or the day after. */
const LOOKAHEAD_DAYS = 2;

const daysBetween = (from, to) =>
  Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86400000);

/**
 * What the agent should do with one parcel's plan, without doing it. Pure, so
 * the rules are tested without a database.
 *
 * @returns {{ act: 'schedule'|'check'|'skip', reason: string, date?: string }}
 */
function decide(result, today) {
  if (!result || result.status !== 'ok') {
    return { act: 'skip', reason: result?.status || 'no plan' };
  }
  if (result.rainfed) return { act: 'skip', reason: 'rainfed' };
  const next = result.next;
  if (!next) return { act: 'skip', reason: 'no watering needed this week' };
  const inDays = daysBetween(today, next.date);
  if (inDays > LOOKAHEAD_DAYS) return { act: 'skip', reason: `short in ${inDays} days`, date: next.date };
  if (result.satellite && result.satellite.agrees === false && result.satellite.reading === 'moist') {
    return { act: 'check', reason: result.satellite.note, date: next.date };
  }
  return { act: 'schedule', reason: next.reason, date: next.date };
}

async function runIrrigationAgent({ parcelIds = null, cropLoader, sceneLoader } = {}) {
  const loaders = {
    ...(cropLoader ? { cropLoader } : {}),
    ...(sceneLoader ? { sceneLoader } : {}),
  };
  const parcels = await repo.parcelsWithActivePlan(parcelIds);
  const result = { parcels: parcels.length, scheduled: 0, moved: 0, kept: 0, checks: 0,
                   skipped: 0, failed: 0, errors: [] };

  for (const parcel of parcels) {
    try {
      const { plan, today, result: irrigation } =
        await weatherService.irrigationPlanForParcel(parcel.id, loaders);
      const decision = decide(irrigation, today);

      if (decision.act === 'skip') { result.skipped += 1; continue; }

      if (decision.act === 'check') {
        // Logged once per watering date; the dedupe key makes a rerun silent.
        const risk = await riskService.record({
          parcelId: parcel.id,
          source: 'agent',
          riskType: 'irrigation_check',
          severity: 'low',
          headline: `Check the soil before watering ${parcel.name}`.slice(0, 200),
          detail: decision.reason,
          details: { date: decision.date, satellite: irrigation.satellite },
          actionTaken: 'Watering not scheduled automatically; the manager was asked to check the soil.',
          dedupeKey: `irrigation_check:${decision.date}`,
        });
        if (risk) {
          result.checks += 1;
          await notifications.notifyMany(await managersOfParcel(parcel.id), 'calendar_activity_due', {
            title: `${parcel.name}: check the soil before watering`,
            body: decision.reason,
            entityType: 'parcel',
            entityId: parcel.id,
          });
        }
        continue;
      }

      const out = await weatherService.scheduleIrrigationFor(parcel.id, { date: decision.date }, loaders);
      if (out.created) result.scheduled += 1;
      if (out.movedFrom) {
        result.moved += 1;
        // createAgentTask already told everyone about a new task; a moved one is
        // news only when its date changed.
        const audience = [parcel.owner_id, ...(await managersOfParcel(parcel.id))];
        await notifications.notifyMany(audience, 'calendar_rescheduled', {
          title: `${plan?.parcelName || parcel.name}: watering moved to ${decision.date}`,
          body: `Was ${out.movedFrom}. ${decision.reason}`,
          entityType: 'task',
          entityId: out.taskId,
        });
      }
      if (!out.created && !out.movedFrom) result.kept += 1;
    } catch (err) {
      result.failed += 1;
      result.errors.push({ parcelId: parcel.id, message: err.message });
    }
  }
  return result;
}

module.exports = { runIrrigationAgent, decide, LOOKAHEAD_DAYS };
