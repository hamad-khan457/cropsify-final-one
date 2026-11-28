/**
 * FR10.5: email the weekly and monthly reports admins scheduled.
 *
 * Recorded in job_runs like every job, so System health shows it as stale if it
 * stops running. The claiming and the sending live in report.service.
 */
const reports = require('../modules/reports/report.service');

const sendScheduledReports = (opts) => reports.sendDue(opts);

module.exports = { sendScheduledReports };
