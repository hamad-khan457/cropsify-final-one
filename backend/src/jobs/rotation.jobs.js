/**
 * The end of a season (FR2.14, M2 FE-4): "after each season the system
 * automatically recommends the next crop ... without requiring any manual input
 * from the landowner."
 *
 * A season is over when its harvest activity is marked done, or when the planned
 * harvest date is more than HARVEST_GRACE_DAYS behind us — a landowner who never
 * taps "complete" would otherwise never be told what to grow next. Closing goes
 * through plan.service.endSeason, the same path as the landowner's own close: the
 * crop is recorded in the parcel's history and the next crop is suggested.
 *
 * A suggestion that failed (the agro service was down) is retried on later runs
 * for RETRY_WITHIN_DAYS, until the parcel has a new season.
 */
const planRepo = require('../modules/plans/plan.repository');
const planService = require('../modules/plans/plan.service');
const recommendationRepo = require('../modules/recommendations/recommendation.repository');
const recommendationService = require('../modules/recommendations/recommendation.service');

/** Harvests run late; two weeks past the planned date the season is taken as over. */
const HARVEST_GRACE_DAYS = 14;
const RETRY_WITHIN_DAYS = 30;

/** `parcelIds` limits a run to those parcels — the tests share the dev database. */
async function closeFinishedSeasons({
  graceDays = HARVEST_GRACE_DAYS, retryWithinDays = RETRY_WITHIN_DAYS, parcelIds = null,
} = {}) {
  let retried = 0;
  let failed = 0;
  // Retries first, so a season closed below is not suggested for twice in one run.
  for (const plan of await recommendationRepo.findSeasonsWithoutSuggestion(retryWithinDays, { parcelIds })) {
    try {
      if (await recommendationService.suggestNextCrop(plan)) retried += 1;
    } catch (err) {
      failed += 1;
      console.error('[rotation] suggestion retry failed for plan', plan.id, err.message);
    }
  }

  let closed = 0;
  for (const plan of await planRepo.findFinishedSeasons(graceDays, { parcelIds })) {
    const reason = plan.harvest_date && plan.harvest_date < new Date().toISOString().slice(0, 10)
      ? `Closed automatically: harvest was planned for ${plan.harvest_date}`
      : 'Closed automatically: harvest marked done';
    if (await planService.endSeason(plan.id, { closeReason: reason })) closed += 1;
  }
  return { closed, retried, failed };
}

module.exports = { closeFinishedSeasons, HARVEST_GRACE_DAYS, RETRY_WITHIN_DAYS };
