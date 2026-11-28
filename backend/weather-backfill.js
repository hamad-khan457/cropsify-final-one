/**
 * Fill two years of daily weather history now, rather than waiting for the job.
 *
 *   npm run weather:backfill -- [parcelId ...|all] [--db 127.0.0.1:5433]
 *
 * Runs exactly what the scheduled `backfill_weather_history` job runs
 * (weather.jobs.backfillWeatherHistory) — jobs do not run at server start, so a
 * new parcel would otherwise have no history for up to six hours. Safe to run
 * again: it resumes from each parcel's newest archived day.
 *
 * The database defaults to the Docker container's host port, 127.0.0.1:5433 —
 * on this project's dev machine a native PostgreSQL owns localhost:5432.
 */
const path = require('path');
require('dotenv').config({ path: path.join(__dirname, '.env') });
require('dotenv').config({ path: path.join(__dirname, '..', '.env') });

const argv = process.argv.slice(2);
const dbAt = argv.indexOf('--db');
const db = dbAt >= 0 ? argv.splice(dbAt, 2)[1] : '127.0.0.1:5433';
const [dbHost, dbPort] = String(db).split(':');
process.env.DB_HOST = dbHost;
process.env.DB_PORT = dbPort || '5432';
// The database module logs every query under NODE_ENV=development.
process.env.NODE_ENV = 'weather-backfill';

const { pool } = require('./src/config/database');
const { backfillWeatherHistory } = require('./src/jobs/weather.jobs');

const parcelIds = argv.length && argv[0] !== 'all' ? argv : null;

backfillWeatherHistory({ parcelIds })
  .then((result) => {
    console.log(`Parcels: ${result.parcels} · fetched: ${result.fetched} · `
      + `already up to date: ${result.upToDate} · deleted mid-run: ${result.removed} · `
      + `days stored: ${result.days} · failed: ${result.failed}`);
    for (const e of result.errors) console.log(`  ✗ ${e.parcelId}: ${e.message}`);
    if (result.failed) process.exitCode = 1;
  })
  .catch((err) => { console.error('Backfill failed:', err.message); process.exitCode = 1; })
  .finally(() => pool.end().then(() => process.exit()));
