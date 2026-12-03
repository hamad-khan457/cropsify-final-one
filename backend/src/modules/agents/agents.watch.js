/**
 * Agent 3 — disease early warning (SRS BO-6, M6 FE-6 "monitoring schedules",
 * M8 FE-5).
 *
 * The weather advisory already knows when the coming days favour a crop's main
 * disease (weather.advisory DISEASE_WEATHER: yellow rust on wheat and barley,
 * blast on rice, late blight on potato and tomato, leaf blight on maize,
 * Ascochyta on chickpea, boll rot on cotton) — but it only said so to someone
 * who opened the weather screen. This agent acts on it: a scouting task for the
 * manager, filed in the Risk Log, before the disease shows.
 *
 * The manager's scan from that walk is what Agent 1 (agents.disease) picks up,
 * so prevention hands over to treatment without anyone in between.
 *
 * Rules, all stated:
 *  - only a parcel with a running season, at a growing stage the rule covers;
 *  - "favourable" is the advisory's own rule: at least 2 of the next 3 days at
 *    the disease's humidity and temperature band — a weather risk, never a
 *    diagnosis, and the task says so;
 *  - at most one per parcel and crop per week (the Risk Log's dedupe key), and
 *    none while the last one is still open.
 *
 * Safe to run twice: the dedupe key makes a second run a no-op.
 */
const repo = require('./agents.repository');
const riskService = require('../risks/risk.service');
const weatherService = require('../weather/weather.service');
const { managersOfParcel } = require('../parcels/parcel.access');

const RISK_TYPE = 'disease_watch';
/** The walk is worth doing before the favourable days arrive: due the next morning. */
const SCOUT_DUE_DAYS = 1;

/** Monday of the week `day` is in, as 'YYYY-MM-DD' — the dedupe window. */
function weekOf(day) {
  const d = new Date(`${day}T00:00:00Z`);
  const back = (d.getUTCDay() + 6) % 7; // Monday = 0
  return weatherService.addDays(day, -back);
}

async function runDiseaseWatch({ now = new Date(), parcelIds = null } = {}) {
  const parcels = await repo.parcelsWithActivePlan(parcelIds);
  const result = { parcels: parcels.length, watches: 0, tasksRaised: 0, alreadyOpen: 0,
                   failed: 0, errors: [] };

  for (const parcel of parcels) {
    try {
      const watch = await weatherService.diseaseWatchForParcel(parcel.id, { now });
      if (!watch) continue;
      result.watches += 1;

      if (await riskService.findOpen(parcel.id, 'weather', RISK_TYPE)) {
        result.alreadyOpen += 1;
        continue;
      }

      const instructions = [
        watch.detail,
        `Why: ${watch.basis}`,
        'Walk the field, upwind side first. Scan any spotted or discoloured leaves with Disease '
          + 'Check — a confirmed disease raises its own treatment task.',
      ].join('\n');

      const risk = await riskService.recordAndAssign({
        parcelId: parcel.id,
        source: 'weather',
        riskType: RISK_TYPE,
        severity: 'medium',
        headline: `${watch.title} on ${parcel.name}`.slice(0, 200),
        detail: watch.detail,
        details: { disease: watch.disease, cropId: watch.cropId, crop: watch.cropName,
                   stage: watch.stage, basis: watch.basis },
        actionTaken: (await managersOfParcel(parcel.id)).length
          ? 'Scouting task assigned to the parcel\'s manager.'
          : 'Scouting task created; no manager is assigned to this parcel yet.',
        dedupeKey: `${RISK_TYPE}:${watch.cropId}:${weekOf(watch.today)}`,
      }, {
        taskTitle: `Scout for ${watch.disease}`,
        taskInstructions: instructions,
        priority: 'medium',
        dueAt: new Date(`${weatherService.addDays(watch.today, SCOUT_DUE_DAYS)}T09:00:00.000Z`),
      });
      if (risk?.task_id) result.tasksRaised += 1;
    } catch (err) {
      result.failed += 1;
      result.errors.push({ parcelId: parcel.id, message: err.message });
    }
  }
  return result;
}

module.exports = { runDiseaseWatch, weekOf, RISK_TYPE };
