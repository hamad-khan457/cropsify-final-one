/**
 * Run the satellite strategy by hand and print every step.
 *
 *   npm run satellite:run -- <parcelId ...|all> [--trim 5] [--days 14] [--save]
 *                            [--db 127.0.0.1:5433] [--json results.json] [--verbose]
 *
 * By default this is a dry run: it reads the parcel and real imagery, runs
 * steps 1–7 with the same code the scheduled job uses (satellite.strategy.js),
 * prints what each step produced, and writes nothing. `--save` stores the passes,
 * zones, risks and tasks exactly as the job would.
 *
 * Imagery is fetched by the satellite microservice (ml/satellite-service): from
 * Google Earth Engine when it is configured with GEE_PROJECT and a service-account
 * key, otherwise from Element 84 Earth Search (no account needed).
 *
 * The database defaults to the Docker container's host port, 127.0.0.1:5433 —
 * on this project's dev machine a native PostgreSQL owns localhost:5432, and the
 * DB_PORT in .env reaches the wrong database from the host.
 */
const path = require('path');
require('dotenv').config({ path: path.join(__dirname, '.env') });
require('dotenv').config({ path: path.join(__dirname, '..', '.env') });

// ---------------------------------------------------------------------------
// Arguments (parsed before the database module is loaded: it reads DB_* once)
// ---------------------------------------------------------------------------
const argv = process.argv.slice(2);
const flag = (name, fallback) => {
  const i = argv.indexOf(`--${name}`);
  if (i < 0) return fallback;
  const v = argv[i + 1];
  argv.splice(i, 2);
  return v;
};
const has = (name) => {
  const i = argv.indexOf(`--${name}`);
  if (i < 0) return false;
  argv.splice(i, 1);
  return true;
};

const save = has('save');
// The database module logs every query under NODE_ENV=development, which buries
// the step output. Nothing else this script loads reads NODE_ENV.
if (!has('verbose')) process.env.NODE_ENV = 'satellite-run';
const trimM = Number(flag('trim', process.env.SATELLITE_EDGE_TRIM_M ?? 5));
const days = Number(flag('days', 14));
const jsonOut = flag('json', null);
const [dbHost, dbPort] = String(flag('db', '127.0.0.1:5433')).split(':');
const targets = argv;

if (!targets.length || !Number.isFinite(trimM) || trimM < 0 || !Number.isFinite(days) || days < 1) {
  console.log(`Usage: npm run satellite:run -- <parcelId ...|all> [--trim 5] [--days 14] [--save]
                              [--db 127.0.0.1:5433] [--json results.json]`);
  process.exit(1);
}
process.env.DB_HOST = dbHost;
process.env.DB_PORT = dbPort || '5432';

const fs = require('fs');
const { pool } = require('./src/config/database');
const repo = require('./src/modules/satellite/satellite.repository');
const strategy = require('./src/modules/satellite/satellite.strategy');
const satelliteJobs = require('./src/jobs/satellite.jobs');
const { managersOfParcel } = require('./src/modules/parcels/parcel.access');

// ---------------------------------------------------------------------------
// Printing
// ---------------------------------------------------------------------------
const f2 = (v) => (v === null || v === undefined ? '—' : Number(v).toFixed(2));
const int = (v) => Math.round(v).toLocaleString('en-US');
const line = (step, text) => console.log(`  ${step.padEnd(8)}${text}`);
const sub = (text) => console.log(`          ${text}`);

async function runParcel(id, provider, now) {
  // Steps 1 and 2 (PostGIS).
  const parcel = await repo.parcelForAnalysis(id, { edgeTrimM: trimM });
  if (!parcel) {
    console.log(`\n${id}: no such parcel, or it has no boundary — nothing to analyse.`);
    return { parcelId: id, error: 'no boundary' };
  }
  console.log(`\n━━ ${parcel.name}  (${parcel.id})  ${(parcel.area_m2 / 4046.86).toFixed(2)} acres ${'━'.repeat(20)}`);
  line('Step 1', `Boundary from PostGIS     ${int(parcel.area_m2)} m² · ${parcel.boundary.coordinates[0].length - 1} corners · UTM EPSG:${parcel.srid}`);
  if (parcel.trim.appliedM > 0) {
    line('Step 2', `Trim the edges            ${parcel.trim.appliedM} m inwards → ${int(parcel.trim.areaM2)} m² kept (${Math.round((parcel.trim.areaM2 / parcel.area_m2) * 100)}%)`);
  } else if (trimM > 0) {
    line('Step 2', `Trim the edges            NOT applied — the parcel is narrower than ${trimM * 2} m; using the whole parcel`);
  } else {
    line('Step 2', 'Trim the edges            off (--trim 0)');
  }

  // Steps 3–6: imagery and analysis. With Earth Search the satellite service
  // fetches the window itself; a provider that runs here (Earth Engine) fetches
  // first and sends the passes.
  const until = now;
  const since = new Date(now.getTime() - days * 86400000);
  const started = Date.now();
  const loadPrevious = async (acquiredOn) => {
    const prev = await repo.previousUsableScene(parcel.id, acquiredOn);
    return prev && { pixels: prev.pixels, acquiredOn: prev.acquired_on };
  };
  let analyses;
  try {
    const passes = provider.fetchScenes
      ? await provider.fetchScenes({ ring: parcel.trim.ring, srid: parcel.srid, since, until })
      : null;
    analyses = await strategy.analyseParcel(parcel, passes, {
      now, loadPrevious, window: passes ? null : { since, until },
    });
  } catch (err) {
    line('Step 3', `NDVI and NDMI             FAILED (${provider.name}): ${err.message}`);
    return { parcelId: id, name: parcel.name, error: err.message };
  }
  const where = provider.inService ? `${provider.name}, fetched by the satellite service` : provider.name;
  line('Step 3', `NDVI and NDMI             ${where} · ${analyses.length} pass(es) since ${since.toISOString().slice(0, 10)} · ${Math.round((Date.now() - started) / 1000)} s`);

  const managers = await managersOfParcel(parcel.id);

  for (const a of analyses) {
    const s3 = a.step3;
    console.log(`\n   Pass ${a.acquiredOn}  ${a.imageIds.join(' + ')}`);
    line('Step 3', `${s3.received} pixels received · ${s3.outsideTrim} outside the trimmed edge · ${s3.pixels.length} kept · cloud ${f2(s3.cloudPct)}% → ${s3.status.toUpperCase()}`);
    if (s3.stats.pixelCount) {
      sub(`NDVI min ${f2(s3.stats.ndviMin)} · mean ${f2(s3.stats.ndviMean)} · max ${f2(s3.stats.ndviMax)}   NDMI mean ${f2(s3.stats.ndmiMean)}`);
    }
    if (s3.status !== 'usable') { sub('Too cloudy to map — steps 4–7 skipped for this pass.'); continue; }

    line('Step 4', `Removed ${a.step4.removedHealthy} healthy pixels (NDVI ≥ ${a.step4.threshold.toFixed(2)}) → ${a.step4.weakCount} weak pixels left`);
    const s5 = a.step5;
    line('Step 5', `${s5.model} (eps ${s5.params.eps} m, min ${s5.params.minPoints} pixels): ${s5.clustersFound} cluster(s), ${s5.noise} noise pixel(s), ${s5.tooSmall} under ${s5.minZoneHa} ha`);
    if (!a.zones.length) sub('No zone large enough to act on.');

    for (const z of a.zones) {
      sub(`Zone ${z.zoneNo}: ${z.areaHa.toFixed(2)} ha (${z.pixelCount} px) · centroid ${z.lat.toFixed(6)}, ${z.lng.toFixed(6)}`);
      line('Step 6', `Zone NDVI ${f2(z.meanNdvi)} vs rest of field ${f2(z.restMeanNdvi)} (${Math.round(z.restShare * 100)}% of the field) · NDMI ${f2(z.meanNdmi)}`);
      sub(z.prevMeanNdvi === null
        ? 'No earlier pass covering this zone to compare with.'
        : `Same pixels on ${z.prevAcquiredOn}: NDVI ${f2(z.prevMeanNdvi)} → change ${z.ndviDropPct > 0 ? '-' : '+'}${Math.abs(z.ndviDropPct).toFixed(1)}%`);
      sub(`${z.severity.toUpperCase()} · ${z.likelyCause} · ${z.confirmed ? 'CONFIRMED' : 'NOT CONFIRMED'} — ${z.confirmation}`);
      if (z.task) {
        line('Step 7', `TASK "${z.task.taskTitle}" · ${z.task.priority} · due ${z.task.dueAt.toISOString().slice(0, 10)}`);
        sub(managers.length ? `→ the parcel's manager (${managers.length} assigned)` : '→ no manager is assigned to this parcel: the task would be unassigned');
        sub(`Google Maps: ${z.task.taskInstructions.match(/https:\/\/\S+/)?.[0]}`);
      } else {
        line('Step 7', 'No task — not confirmed by step 6.');
      }
    }
  }

  let saved = null;
  if (save) {
    // The analyses just printed, stored as they are: no second fetch.
    saved = await satelliteJobs.processParcel(parcel, { provider, now, lookbackDays: days, analyses });
    console.log(`\n   SAVED: ${saved.scenes} new pass(es), ${saved.zones} zone(s), ${saved.tasksRaised} new task(s)`
      + ' (passes already stored are skipped).');
  }

  return {
    parcelId: parcel.id, name: parcel.name, areaM2: parcel.area_m2, trim: { ...parcel.trim, ring: undefined },
    provider: provider.name, saved,
    passes: analyses.map((a) => ({
      acquiredOn: a.acquiredOn, imageIds: a.imageIds, status: a.step3.status, cloudPct: a.step3.cloudPct,
      received: a.step3.received, kept: a.step3.pixels.length, stats: a.step3.stats,
      weak: a.step4?.weakCount ?? null, model: a.step5 && { ...a.step5, zones: undefined },
      zones: a.zones.map((z) => ({ ...z, pixels: undefined })),
    })),
  };
}

async function main() {
  let provider;
  try {
    provider = await satelliteJobs.serviceProvider();
  } catch (err) {
    console.log(`Satellite service unreachable: ${err.message}`);
    process.exitCode = 1;
    return;
  }
  if (!provider.isConfigured()) {
    console.log(`Satellite provider unavailable: ${provider.unconfigured}`);
    process.exitCode = 1;
    return;
  }
  const ids = targets.includes('all') ? await repo.analysableParcelIds() : targets;
  console.log(`Satellite strategy run — ${save ? 'SAVING results' : 'dry run, nothing is written'} · `
    + `provider ${provider.name} · edge trim ${trimM} m · last ${days} days · ${ids.length} parcel(s)`);

  const now = new Date();
  const results = [];
  for (const id of ids) results.push(await runParcel(id, provider, now));
  if (jsonOut) {
    fs.writeFileSync(jsonOut, JSON.stringify(results, null, 1));
    console.log(`\nFull results written to ${jsonOut}`);
  }
}

main()
  .catch((err) => { console.error('Run failed:', err.message); process.exitCode = 1; })
  .finally(() => pool.end().then(() => process.exit()));
