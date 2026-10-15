/**
 * The 7 PM daily email summary — what the Email switch in the app turns on.
 *
 * Exported and driven directly by the tests; the scheduler only supplies the
 * clock. Idempotent through email_digests' (user_id, digest_date) key: a user
 * is claimed before the mail is sent and released if it fails, so a retry
 * within the hour sends the ones that failed and nobody gets two.
 *
 * Nothing is sent on a day with nothing new — an empty summary teaches people
 * to ignore the next one.
 */
const notifications = require('../modules/notifications/notification.service');
const notificationRepo = require('../modules/notifications/notification.repository');
// The module, not destructured, so tests can stand in for SMTP.
const mailer = require('../utils/email.utils');
const { localDate } = require('./briefing.jobs');

/** Local send time. Pakistan is UTC+5 year-round. */
const SEND_HOUR_PKT = 19;
const PKT_OFFSET_MINUTES = 5 * 60;

function localHour(now) {
  return Math.floor(
    ((now.getUTCHours() * 60 + now.getUTCMinutes() + PKT_OFFSET_MINUTES) % (24 * 60)) / 60,
  );
}

/**
 * @param now      the clock (tests)
 * @param force    send outside 19:00 (tests, or a manual run)
 * @param userIds  only these users (tests share the dev database)
 */
async function sendEmailDigests({ now = new Date(), force = false, userIds = null } = {}) {
  if (!force && localHour(now) !== SEND_HOUR_PKT) {
    return { sent: 0, skipped: 'not 7pm local' };
  }

  const date = localDate(now);
  const recipients = await notificationRepo.digestRecipients(userIds, date);
  const result = { recipients: recipients.length, sent: 0, empty: 0, already: 0, failed: 0 };

  for (const user of recipients) {
    try {
      // Already mailed today: nothing to compose (the claim below still guards
      // against two runs racing).
      if (user.sent_today) {
        result.already += 1;
        continue;
      }
      const digest = await notifications.composeDigest(user, { now });
      if (!digest) {
        result.empty += 1;
        continue;
      }
      if (!await notificationRepo.claimDigest(user.id, date, digest.total)) {
        result.already += 1;
        continue;
      }
      try {
        await mailer.sendDigestEmail(user.email, { ...digest, date });
        result.sent += 1;
      } catch (err) {
        await notificationRepo.releaseDigest(user.id, date);
        throw err;
      }
    } catch (err) {
      // One mailbox failing must not cost everyone else their summary.
      result.failed += 1;
      console.error('[digest] failed for', user.id, err.message);
    }
  }
  return result;
}

module.exports = { sendEmailDigests, SEND_HOUR_PKT };
