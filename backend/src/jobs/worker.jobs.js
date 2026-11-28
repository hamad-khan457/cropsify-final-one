/**
 * Scheduled work for attendance.
 *
 * Exported and called directly by the tests; the scheduler only supplies the
 * clock. Must be safe to run twice — see src/jobs/index.js.
 */
const repo = require('../modules/workers/worker.repository');

/** Local end of the working day, in PKT (UTC+5, no daylight saving). */
const END_OF_DAY_HOUR_PKT = 18;
const PKT_OFFSET_MINUTES = 5 * 60;

/**
 * ER21: close out anyone who checked in and never checked out.
 *
 * Flagged `auto_checkout` rather than recorded as a normal departure, because
 * the system does not know when they actually left — pretending otherwise would
 * put a made-up time into the record that decides someone's pay.
 *
 * Idempotent: the query only finds rows where check_out_at is still null.
 * `endOfDayHour` is the admin's setting (auto_checkout_hour_pkt); the scheduler
 * passes it in.
 */
async function autoCheckOutWorkers({ now = new Date(), endOfDayHour = END_OF_DAY_HOUR_PKT } = {}) {
  const localHour = Math.floor(
    ((now.getUTCHours() * 60 + now.getUTCMinutes() + PKT_OFFSET_MINUTES) % (24 * 60)) / 60,
  );
  // Before the end of the day there is nothing to close: people are still working.
  if (localHour < endOfDayHour) {
    return { open: 0, closed: 0, skipped: 'before end of day' };
  }

  const open = await repo.findOpenCheckIns();
  const closed = [];
  for (const record of open) {
    if (await repo.checkOut(record.worker_id, { auto: true })) closed.push(record.id);
  }
  return { open: open.length, closed: closed.length, ids: closed };
}

module.exports = { autoCheckOutWorkers, END_OF_DAY_HOUR_PKT };
