/**
 * Scheduled work for disease treatments: ask for a re-scan once a treatment has
 * had time to work (M6 FE-5).
 *
 * Exported and run directly by the tests; nothing here knows about timers.
 *
 * Safe to run twice. Each treatment is claimed in `scan_rescan_requests` before
 * its task is raised, so two overlapping runs cannot both raise one.
 */
const repo = require('../modules/scan/scan.repository');
const taskService = require('../modules/tasks/task.service');

/** Days after a treatment before asking whether it worked, and the latest day the task is due. */
const RESCAN_AFTER_DAYS = 7;
const RESCAN_DUE_DAYS = 10;
/** Older than this, a reminder is noise: the spray is from another stage of the crop. */
const RESCAN_GIVE_UP_DAYS = 30;

const DAY_MS = 24 * 60 * 60 * 1000;

/**
 * Raise a "re-scan this spot" task for each treatment 7+ days old with no
 * follow-up. It is a disease task linked to the original scan, assigned to the
 * parcel's manager, due ten days after the treatment (or tomorrow, if the job is
 * running late).
 */
async function requestRescans({ now = new Date() } = {}) {
  const due = await repo.findTreatmentsDueRescan({
    minDays: RESCAN_AFTER_DAYS, maxDays: RESCAN_GIVE_UP_DAYS, now,
  });
  const raised = [];

  for (const t of due) {
    if (!(await repo.claimRescan(t.id))) continue; // another run got there first

    const appliedAt = new Date(t.applied_at);
    const target = new Date(appliedAt.getTime() + RESCAN_DUE_DAYS * DAY_MS);
    const dueAt = target > now ? target : new Date(now.getTime() + DAY_MS);
    const what = t.method === 'chemical' && t.product ? t.product : `${t.method} treatment`;

    try {
      const task = await taskService.createAgentTask({
        parcelId: t.parcel_id,
        title: `Re-scan: ${t.disease}`,
        instructions: `${what} was applied for ${t.disease} on `
          + `${appliedAt.toDateString()}. Scan the same plants again and rate how well it worked, `
          + 'so the parcel record shows whether the treatment did its job.',
        priority: 'medium',
        source: 'disease',
        dueAt,
        scanId: t.scan_id,
      });
      await repo.setRescanTask(t.id, task.id);
      raised.push(task.id);
    } catch (err) {
      // Give the claim back so tomorrow's run tries again.
      console.error('[scan.jobs] could not raise a re-scan task for', t.id, err.message);
      await repo.releaseRescan(t.id);
    }
  }
  return { due: due.length, raised: raised.length, ids: raised };
}

module.exports = { requestRescans, RESCAN_AFTER_DAYS, RESCAN_DUE_DAYS, RESCAN_GIVE_UP_DAYS };
