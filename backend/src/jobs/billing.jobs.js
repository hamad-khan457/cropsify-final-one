/**
 * Pro paid through JazzCash, kept honest without anyone opening the app.
 *
 *  - A payment the app stopped waiting for (phone locked, connection lost) is
 *    asked about by reference, and settled — Pro switches on even if the
 *    landowner never comes back to the billing screen.
 *  - Nothing renews by itself, so a reminder goes out a few days before paid Pro
 *    ends, and a notice when it has ended. Each once per paid period.
 *
 * Exported and driven directly by the tests; `userIds` narrows every step to
 * those landowners, since the tests share the dev database.
 */
const billing = require('../modules/billing/billing.service');

async function runBillingRenewals({ userIds = null } = {}) {
  return {
    payments: await billing.settleStale({ userIds }),
    ...(await billing.remindExpiring({ userIds })),
    ...(await billing.notifyExpired({ userIds })),
  };
}

module.exports = { runBillingRenewals };
