/**
 * The scheduler's catch-up: what a restart owes, decided from job_runs.
 *
 * Runs against the shared test database, so it dates its rows ten years ahead —
 * where they are the newest for their job whatever else is in the table — and
 * deletes them afterwards.
 */
const { pool } = require('../src/config/database');
const { overdueJobs, JOBS } = require('../src/jobs');

const now = new Date(Date.now() + 10 * 365 * 24 * 3600 * 1000);
const minutesAgo = (m) => new Date(now.getTime() - m * 60 * 1000);
const inserted = [];

async function ranAt(jobName, at) {
  const { rows } = await pool.query(
    `INSERT INTO job_runs (job_name, started_at, finished_at, status) VALUES ($1, $2, $2, 'ok') RETURNING id`,
    [jobName, at],
  );
  inserted.push(rows[0].id);
}

afterAll(async () => {
  if (inserted.length) await pool.query('DELETE FROM job_runs WHERE id = ANY($1)', [inserted]);
  await pool.end();
});

describe('overdueJobs', () => {
  it('owes a job whose last run is a full interval ago, not one that ran within it', async () => {
    await ranAt('poll_satellite', minutesAgo(JOBS.poll_satellite.everyMinutes + 1));
    await ranAt('import_market_prices', minutesAgo(60));

    const due = await overdueJobs(now);
    expect(due).toContain('poll_satellite');
    expect(due).not.toContain('import_market_prices');
  });

  it('counts the newest run, so a recent run cancels an old one', async () => {
    await ranAt('suggest_activities', minutesAgo(10 * 24 * 60));
    await ranAt('suggest_activities', minutesAgo(5));

    expect(await overdueJobs(now)).not.toContain('suggest_activities');
  });

  it('owes every job when the clock has moved past all of their intervals', async () => {
    const farFuture = new Date(now.getTime() + 365 * 24 * 3600 * 1000);
    expect((await overdueJobs(farFuture)).sort()).toEqual(Object.keys(JOBS).sort());
  });
});
