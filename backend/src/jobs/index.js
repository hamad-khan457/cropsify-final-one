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
const { pollWeather } = require('./weather.jobs');
const { suggestUpcomingActivities, rescheduleForWeather } = require('./plan.jobs');
const { sendDailyBriefings } = require('./briefing.jobs');

/**
 * name → { everyMinutes, run }
 * Jobs are staggered so two do not wake at the same moment on the hour.
 */
const JOBS = {
  escalate_overdue_tasks: { everyMinutes: 30, run: escalateOverdueTasks },
  spawn_recurring_tasks:  { everyMinutes: 60, run: spawnRecurringTasks },
  auto_check_out_workers: { everyMinutes: 45, run: autoCheckOutWorkers },
  // ER28: every 30 minutes, for every parcel with a boundary.
  poll_weather:           { everyMinutes: 30, run: pollWeather },
  // Runs on a longer cycle than the poller: it reads the alerts that job
  // raised, and a calendar that reshuffles every half hour is not a calendar.
  reschedule_for_weather: { everyMinutes: 180, run: rescheduleForWeather },
  suggest_activities:     { everyMinutes: 360, run: suggestUpcomingActivities },
  // Checks every half hour and only acts at 07:00 local, so a restart cannot
  // miss the window and nobody is woken at midnight.
  daily_briefings:        { everyMinutes: 30, run: sendDailyBriefings },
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
    const detail = await job.run();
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
  return timers;
}

function stop() {
  timers.forEach(clearInterval);
  timers.length = 0;
}

module.exports = { start, stop, runJob, JOBS };
