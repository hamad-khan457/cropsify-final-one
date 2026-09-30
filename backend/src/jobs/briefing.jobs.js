/**
 * The 07:00 morning briefing (FR1.18, ER32).
 *
 * Exported and driven directly by the tests; the scheduler only supplies the
 * clock. Idempotent through the unique key on (user_id, briefing_date), so a
 * retry after a partial run cannot send anybody a second briefing.
 */
const { query } = require('../config/database');
const dashboard = require('../modules/dashboard/dashboard.service');

/** Local send time. Pakistan is UTC+5 year-round. */
const SEND_HOUR_PKT = 7;
const PKT_OFFSET_MINUTES = 5 * 60;

/** Today's date in PKT — the briefing is dated by the farmer's day, not UTC's. */
function localDate(now) {
  const shifted = new Date(now.getTime() + PKT_OFFSET_MINUTES * 60 * 1000);
  return shifted.toISOString().slice(0, 10);
}

function localHour(now) {
  return Math.floor(
    ((now.getUTCHours() * 60 + now.getUTCMinutes() + PKT_OFFSET_MINUTES) % (24 * 60)) / 60,
  );
}

/**
 * Compose and push a briefing to every active landowner.
 *
 * `force` is for the tests and for a manual re-run; the scheduled path waits for
 * the hour so a job that fires every 30 minutes does not send at midnight.
 */
async function sendDailyBriefings({ now = new Date(), force = false } = {}) {
  if (!force && localHour(now) !== SEND_HOUR_PKT) {
    return { sent: 0, skipped: 'not 7am local' };
  }

  const date = localDate(now);
  const { rows: landowners } = await query(
    `SELECT id FROM users WHERE role = 'landowner' AND is_active AND is_verified`,
  );

  const result = { landowners: landowners.length, sent: 0, skipped: 0, failed: 0 };
  for (const user of landowners) {
    try {
      const briefing = await dashboard.briefingFor(user.id);
      const stored = await dashboard.storeBriefing(user.id, briefing, date);
      // Already sent today.
      if (stored) result.sent += 1; else result.skipped += 1;
    } catch (err) {
      // One landowner's briefing failing must not cost everyone else theirs.
      result.failed += 1;
      console.error('[briefing] failed for', user.id, err.message);
    }
  }
  return result;
}

module.exports = { sendDailyBriefings, SEND_HOUR_PKT, localDate };
