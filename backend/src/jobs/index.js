/**
 * The scheduler.
 *
 * Started from server.js, never from app.js — the tests import the app, and a
 * background timer firing during a test run would write rows nothing asked for.
 * It refuses to start under NODE_ENV=test for the same reason.
 *
 * Deliberately in-process: one API container, jobs measured in seconds, and a
 * queue would be infrastructure this project does not need yet. Every run is
 * recorded in `job_runs`, so if that assumption stops holding it will be visible
 * in the data rather than guessed at.
 */
const { query } = require('../config/database');
const { escalateOverdueTasks, spawnRecurringTasks } = require('./task.jobs');
const { autoCheckOutWorkers } = require('./worker.jobs');
const { pollWeather, backfillWeatherHistory } = require('./weather.jobs');
const { pollSatellite } = require('./satellite.jobs');
const {
  suggestUpcomingActivities, assignUpcomingActivities, rescheduleForWeather,
} = require('./plan.jobs');
const { sendDailyBriefings } = require('./briefing.jobs');
const { sendEmailDigests } = require('./digest.jobs');
const { importMarketPrices } = require('./price.jobs');
const { runBillingRenewals } = require('./billing.jobs');
const idempotencyKeys = require('../modules/idempotency/idempotency.repository');
const settings = require('../modules/settings/settings.service');
const { sendScheduledReports } = require('./report.jobs');
const { pushStartedAnnouncements } = require('./announcement.jobs');
const { requestRescans } = require('./scan.jobs');
const { closeFinishedSeasons } = require('./rotation.jobs');
const { runPayouts } = require('../modules/payouts/transfers.service');
const { runWagePayouts } = require('../modules/wages/wages.payouts.service');
const {
  runIrrigationAgent, runDiseaseWatch, verifySatelliteRecoveries, aiAgentDailyReview, processAgentRuns,
} = require('./agent.jobs');

/**
 * name → { everyMinutes, run, flag? }
 * Jobs are staggered so two do not wake at the same moment on the hour.
 *
 * `flag` names the admin switch (system settings, FE-3) that can turn a job off.
 * A switched-off job still records a run that says so: System health then shows
 * "switched off" rather than a stale job that looks broken.
 */
const JOBS = {
  escalate_overdue_tasks: {
    everyMinutes: 30,
    run: async () => escalateOverdueTasks({ graceHours: await settings.get('overdue_escalation_hours') }),
  },
  spawn_recurring_tasks:  { everyMinutes: 60, run: spawnRecurringTasks },
  auto_check_out_workers: {
    everyMinutes: 45,
    run: async () => autoCheckOutWorkers({ endOfDayHour: await settings.get('auto_checkout_hour_pkt') }),
  },
  // ER28: every 30 minutes, for every parcel with a boundary.
  poll_weather:           { everyMinutes: 30, run: pollWeather, flag: 'weather_polling_enabled' },
  // FR8.6: two years of daily history from the archive, incremental per parcel.
  backfill_weather_history: { everyMinutes: 360, run: backfillWeatherHistory },
  // Runs on a longer cycle than the poller: it reads the alerts that job
  // raised, and a calendar that reshuffles every half hour is not a calendar.
  // FR3.1 is weekly per parcel; the job wakes every six hours so a new parcel is
  // picked up the same day (FR2.8) and a failed one is retried inside NFR-P3's 24 h.
  poll_satellite:         { everyMinutes: 360, run: pollSatellite, flag: 'satellite_job_enabled' },
  reschedule_for_weather: { everyMinutes: 180, run: rescheduleForWeather },
  suggest_activities:     { everyMinutes: 360, run: suggestUpcomingActivities },
  // The rolling fortnight: running seasons' activities become the manager's tasks.
  assign_activities:      { everyMinutes: 360, run: assignUpcomingActivities },
  // FR2.14: a finished season is closed and the next crop suggested, unasked.
  close_finished_seasons: { everyMinutes: 360, run: () => closeFinishedSeasons() },
  // Checks every half hour and only acts at 07:00 local, so a restart cannot
  // miss the window and nobody is woken at midnight.
  daily_briefings:        { everyMinutes: 30, run: sendDailyBriefings },
  // The Email switch: one summary at 19:00 local, only on days with news.
  email_digests:          { everyMinutes: 30, run: sendEmailDigests, flag: 'email_digest_enabled' },
  // FR2.10: AMIS uploads mandi rates through the day; each run replaces the day's
  // figures, so four runs a day catch late uploads without ever double-counting.
  import_market_prices:   { everyMinutes: 360, run: importMarketPrices },
  // Stored replies for retried offline requests; a week is far longer than any queue waits.
  prune_idempotency_keys: { everyMinutes: 360, run: () => idempotencyKeys.prune() },
  // Safepay Pro: settle checkouts nobody came back from, and remind before
  // a prepaid month ends — nothing renews by itself.
  billing_renewals:       { everyMinutes: 60, run: () => runBillingRenewals() },
  // Paying managers and workers through Cropsify: settle checkouts nobody came
  // back from, then send, check and retry payouts. Every minute — money in
  // flight should not wait an hour, and a run with nothing due is a few
  // indexed queries.
  process_payouts:        { everyMinutes: 1,
    run: async () => ({ managers: await runPayouts(), workers: await runWagePayouts() }) },
  // M6 FE-5: a treatment 7+ days old with no follow-up gets a "re-scan this spot"
  // task. Daily; claims make a second run in the same day a no-op.
  rescan_after_treatment: { everyMinutes: 1440, run: () => requestRescans() },
  // FR10.14: an announcement scheduled for later is pushed when its window opens.
  push_announcements:     { everyMinutes: 15, run: () => pushStartedAnnouncements() },
  // FR10.5: weekly and monthly admin reports by email.
  send_scheduled_reports: { everyMinutes: 60, run: () => sendScheduledReports() },
  // The farm agents (migration 064). Daily is the irrigation plan's own grain —
  // a watering moved twice a day is not a calendar anyone trusts — and the
  // disease watch dedupes per week anyway.
  irrigation_agent:       { everyMinutes: 1440, run: () => runIrrigationAgent(),
                            flag: 'irrigation_agent_enabled' },
  disease_watch:          { everyMinutes: 1440, run: () => runDiseaseWatch(),
                            flag: 'disease_watch_enabled' },
  // Same cycle as the satellite job, so a new clear pass is judged the day it lands.
  verify_satellite_recoveries: { everyMinutes: 360, run: () => verifySatelliteRecoveries(),
                                 flag: 'satellite_verify_enabled' },
  // The AI farm agent (migration 068). The review checks every half hour and
  // queues once a day per parcel from the review hour; the queue is worked one
  // run at a time, every minute, so the model's rate limits hold.
  ai_agent_daily_review:  { everyMinutes: 30, run: () => aiAgentDailyReview(), flag: 'ai_agent_enabled' },
  process_agent_runs:     { everyMinutes: 1, run: () => processAgentRuns(), flag: 'ai_agent_enabled' },
};

const timers = [];

/**
 * Run one job and record the attempt.
 *
 * A job that throws is caught and written as 'failed': one broken job must not
 * take the API process down with it, and a silent failure is worse than a noisy
 * row nobody reads until they go looking.
 */
async function runJob(name) {
  const job = JOBS[name];
  if (!job) throw new Error(`Unknown job "${name}"`);

  const { rows } = await query(
    `INSERT INTO job_runs (job_name) VALUES ($1) RETURNING id`, [name],
  );
  const runId = rows[0].id;

  try {
    const detail = job.flag && !(await settings.get(job.flag))
      ? { skipped: 'switched off by an admin', flag: job.flag }
      : await job.run();
    await query(
      `UPDATE job_runs SET finished_at = NOW(), status = 'ok', detail = $2 WHERE id = $1`,
      [runId, JSON.stringify(detail)],
    );
    return detail;
  } catch (err) {
    console.error(`[jobs] ${name} failed:`, err.message);
    await query(
      `UPDATE job_runs SET finished_at = NOW(), status = 'failed', detail = $2 WHERE id = $1`,
      [runId, JSON.stringify({ error: err.message })],
    );
    return null;
  }
}

/**
 * The jobs whose last run is at least one interval ago, or that have never run.
 *
 * The intervals restart with the process, so a job on a six-hour cycle never
 * fires on a server restarted more often than that — which on a development
 * machine is always: poll_satellite, the weather backfill and the price import
 * had gone days without a scheduled run. `job_runs` remembers across restarts,
 * so it decides what is owed.
 */
async function overdueJobs(now = new Date()) {
  const { rows } = await query(
    `SELECT job_name, MAX(started_at) AS last_run FROM job_runs GROUP BY job_name`,
  );
  const lastRun = new Map(rows.map((r) => [r.job_name, new Date(r.last_run)]));
  return Object.entries(JOBS)
    .filter(([name, job]) => {
      const last = lastRun.get(name);
      return !last || now - last >= job.everyMinutes * 60 * 1000;
    })
    .map(([name]) => name);
}

/** Run every overdue job once, one at a time. */
async function catchUp(now = new Date()) {
  const due = await overdueJobs(now);
  for (const name of due) await runJob(name);
  return due;
}

/** After boot, so the server is answering requests before the jobs start. */
const CATCH_UP_DELAY_MS = 60 * 1000;

function start() {
  if (process.env.NODE_ENV === 'test') return [];
  if (timers.length) return timers; // already running

  for (const [name, job] of Object.entries(JOBS)) {
    const interval = job.everyMinutes * 60 * 1000;
    const timer = setInterval(() => { runJob(name); }, interval);
    // Do not hold the process open for a timer — a shutdown should not wait.
    if (timer.unref) timer.unref();
    timers.push(timer);
    console.log(`[jobs] ${name} scheduled every ${job.everyMinutes} min`);
  }

  const boot = setTimeout(() => {
    catchUp()
      .then((due) => { if (due.length) console.log(`[jobs] caught up after start: ${due.join(', ')}`); })
      .catch((err) => console.error('[jobs] catch-up failed:', err.message));
  }, CATCH_UP_DELAY_MS);
  if (boot.unref) boot.unref();
  timers.push(boot); // clearInterval clears a timeout too, so stop() covers it
  return timers;
}

function stop() {
  timers.forEach(clearInterval);
  timers.length = 0;
}

module.exports = { start, stop, runJob, overdueJobs, catchUp, JOBS };
