/**
 * The satellite agent (Module 3 — ER8, ER9, ER10; NFR-P3).
 *
 *   1 boundary (PostGIS) → 2 trim the edges → 3 NDVI/NDMI per pixel
 *   → 4 remove healthy pixels → 5 DBSCAN model: zones + centroids
 *   → 6 compare with the rest of the field and the last pass
 *   → 7 Risk Log + investigation task for the manager → notify
 *
 * (the steps themselves are in modules/satellite/satellite.strategy.js) with no
 * landowner in the loop (BO-10). Runs every few hours but visits each
 * parcel weekly; a parcel that failed is retried on the next run, well inside
 * NFR-P3's 24 hours.
 *
 * Steps 3–6 run in the satellite microservice (ml/satellite-service), which also
 * fetches the imagery — from Google Earth Engine or Element 84's Earth Search,
 * whichever it is configured for. This job sends the trimmed boundary and a date
 * window, and stores what comes back. The provider is still a parameter, as in
 * weather.jobs, so the tests can supply synthetic passes and run the whole
 * pipeline — the service's analysis included, in real PostGIS — without the
 * network; see serviceProvider.
 *
 * Safe to run twice: a pass already stored for that parcel and date is skipped,
 * zones are unique per scene, and the Risk Log dedupes on scene date and zone.
 */
const repo = require('../modules/satellite/satellite.repository');
const rules = require('../modules/satellite/satellite.service');
const strategy = require('../modules/satellite/satellite.strategy');
const satelliteClient = require('../utils/satellite.client');
const { managersOfParcel } = require('../modules/parcels/parcel.access');
const notifications = require('../modules/notifications/notification.service');
const riskService = require('../modules/risks/risk.service');
const agentTriggers = require('../modules/agents/agents.triggers');
const settings = require('../modules/settings/settings.service');

const DEFAULTS = {
  intervalDays: 7,     // FR3.1: weekly
  retryHours: 6,       // NFR-P3: failed parcels retried within 24 h
  lookbackDays: 30,    // first run: enough history for a week-on-week comparison
  limit: 25,           // parcels per run, so one run cannot take hours
  parcelIds: null,     // all parcels; narrowed only by the tests
  edgeTrimM: strategy.DEFAULT_EDGE_TRIM_M, // step 2: metres trimmed inside the boundary
};

const DAY_MS = 86400000;
const addDays = (isoDate, n) => new Date(Date.parse(isoDate) + n * DAY_MS);


// Earth Search downloads the tiles instead of having Google reduce them: ~80 s a
// pass over a slow link, measured. A first run is therefore shorter (two weeks
// is still several passes, enough for a week-on-week comparison) and a run takes
// fewer parcels, so one wake-up stays within minutes, not hours.
const EARTH_SEARCH_DEFAULTS = { lookbackDays: 14, limit: 5 };

/**
 * The imagery source, as the satellite service reports it on /health. The
 * service decides (SATELLITE_PROVIDER, Earth Engine credentials); this job only
 * needs to know whether it can run, and how big a run to ask for.
 */
async function serviceProvider() {
  const h = await satelliteClient.health();
  return {
    name: h.imagery_provider,
    isConfigured: () => Boolean(h.imagery_configured),
    unconfigured: h.imagery_reason || `imagery provider ${h.imagery_provider} cannot run`,
    inService: true,
    runDefaults: h.imagery_provider === 'earth-search' ? EARTH_SEARCH_DEFAULTS : {},
  };
}

async function pollSatellite({ provider = null, now = new Date(), ...opts } = {}) {
  if (!provider) {
    try {
      provider = await serviceProvider();
    } catch (err) {
      // Nothing is marked: every parcel stays due and the next wake-up tries again.
      return { processed: 0, skipped: err.message };
    }
  }
  const cfg = { ...DEFAULTS, ...provider.runDefaults, ...opts };
  if (!provider.isConfigured()) {
    // Said plainly in job_runs: an empty health map should trace to a missing key
    // in one look, not to a silent no-op.
    return { processed: 0, skipped: provider.unconfigured || 'imagery provider not configured' };
  }

  const parcels = await repo.parcelsDue(now, cfg);
  // `provider` is recorded in job_runs, so a scene can be traced to its source.
  const result = { provider: provider.name || null, due: parcels.length, processed: 0,
                   failed: 0, scenes: 0, zones: 0, tasksRaised: 0, errors: [] };

  for (const parcel of parcels) {
    try {
      const r = await processParcel(parcel, { provider, now, lookbackDays: cfg.lookbackDays });
      result.processed += 1;
      result.scenes += r.scenes;
      result.zones += r.zones;
      result.tasksRaised += r.tasksRaised;
    } catch (err) {
      // One parcel failing does not stop the rest (NFR-P3 counts per parcel).
      result.failed += 1;
      result.errors.push({ parcelId: parcel.id, message: err.message });
      await repo.markFailure(parcel.id, err.message);
    }
  }
  return result;
}

/**
 * One parcel, steps 1–7. Steps 1–2 arrived with the row (repository.parcelsDue),
 * step 3 is the provider, steps 3–7 are satellite.strategy; this function only
 * fetches, stores and acts on what the strategy decided.
 *
 * `passes` may be given (the manual run has already fetched them).
 */
async function processParcel(parcel, { provider, now, lookbackDays, passes = null, analyses = null }) {
  const since = parcel.last_acquired_on
    ? addDays(parcel.last_acquired_on, 1)
    : new Date(now.getTime() - lookbackDays * DAY_MS);
  const loadPrevious = async (acquiredOn) => {
    const prev = await repo.previousUsableScene(parcel.id, acquiredOn);
    return prev && { pixels: prev.pixels, acquiredOn: prev.acquired_on };
  };

  // Steps 3–6. `analyses` may be given (the manual run has them already).
  // Otherwise: passes supplied or fetched by a test's stub provider, or — the
  // normal path — the satellite service fetches the window itself. Either way
  // the imagery covers the *trimmed* boundary (step 2).
  if (!analyses) {
    let fetched = passes;
    if (!fetched && provider.fetchScenes) {
      fetched = await provider.fetchScenes({ ring: parcel.trim.ring, srid: parcel.srid, since, until: now });
    }
    analyses = await strategy.analyseParcel(parcel, fetched, {
      now, loadPrevious, window: fetched ? null : { since, until: now },
    });
  }

  const out = { scenes: 0, zones: 0, tasksRaised: 0 };
  let lastAcquiredOn = parcel.last_acquired_on || null;

  for (const a of analyses) {
    const s3 = a.step3;
    const scene = await repo.insertScene({
      parcelId: parcel.id, acquiredOn: a.acquiredOn, acquiredAt: a.acquiredAt,
      imageIds: a.imageIds, status: s3.status, cloudPct: s3.cloudPct, pixelSize: a.pixelSize, ...s3.stats,
      // A cloudy pass keeps its figures but not its pixels: they describe a
      // fraction of the field and nothing ever draws them.
      pixels: s3.status === 'usable' ? s3.pixels : [],
      edgeTrimM: parcel.trim.appliedM,
    });
    if (!lastAcquiredOn || a.acquiredOn > lastAcquiredOn) lastAcquiredOn = a.acquiredOn;
    if (!scene) continue; // already processed on an earlier run
    out.scenes += 1;

    if (s3.status !== 'usable') continue;
    await repo.updateParcelNdvi(parcel.id, s3.stats.ndviMean, a.acquiredOn);

    for (const zone of a.zones) {
      const boundary = await repo.zoneOutline(zone.pixels, { srid: parcel.srid, pixelSize: a.pixelSize });
      const zoneId = await repo.insertZone({ ...zone, parcelId: parcel.id, sceneId: scene.id, boundary });
      if (!zoneId) continue;
      out.zones += 1;
      // Step 7 only for zones the step 6 comparison confirmed.
      if (zone.task && await actOnZone(parcel, scene, { ...zone, id: zoneId })) out.tasksRaised += 1;
    }
  }

  await repo.markSuccess(parcel.id, lastAcquiredOn);
  return out;
}

/**
 * Step 7: log it and send someone (ER10, FE-3). Returns true when a new task
 * was raised.
 *
 * A zone overlapping a satellite risk that is still open joins that entry
 * instead: the patch nobody has fixed yet is the same problem, not a new one.
 */
async function actOnZone(parcel, scene, zone) {
  const existing = await repo.openRiskOverlapping(parcel.id, zone.id);
  if (existing) {
    await repo.linkZoneToRisk(zone.id, existing);
    return false;
  }

  const { task } = zone;
  const managers = await managersOfParcel(parcel.id);
  const risk = await riskService.recordAndAssign({
    parcelId: parcel.id,
    source: 'satellite',
    riskType: zone.likelyCause,
    severity: zone.severity,
    headline: `${zone.areaHa.toFixed(2)} ha stressed patch in ${parcel.name}`.slice(0, 200),
    detail: zone.confirmation,
    details: {
      zoneId: zone.id, sceneDate: scene.acquired_on, areaHa: zone.areaHa,
      meanNdvi: zone.meanNdvi, meanNdmi: zone.meanNdmi, restMeanNdvi: zone.restMeanNdvi,
      prevMeanNdvi: zone.prevMeanNdvi, ndviDropPct: zone.ndviDropPct,
      lat: zone.lat, lng: zone.lng, mapsUrl: rules.mapsUrl(zone.lat, zone.lng),
    },
    // Say what actually happened: with no manager on the parcel the task exists
    // but nobody has been sent, and the log must not claim otherwise.
    actionTaken: managers.length
      ? 'Investigation task created and assigned to the parcel\'s manager.'
      : 'Investigation task created; no manager is assigned to this parcel yet.',
    dedupeKey: `satellite:${scene.acquired_on}:${zone.zoneNo}`,
  }, task);
  if (!risk) return false; // already logged on an earlier run

  await repo.linkZoneToRisk(zone.id, risk.id);

  const audience = [parcel.owner_id, ...managers];
  await notifications.notifyMany(audience, 'satellite_anomaly', {
    title: `${parcel.name}: ${risk.headline}`,
    body: zone.causeExplanation,
    entityType: 'satellite_zone',
    entityId: zone.id,
  });
  // The AI farm agent reads the new zone with the weather and the stage (never throws).
  await agentTriggers.onSatelliteStress(parcel, scene, zone);
  return Boolean(risk.task_id);
}

/**
 * The first look at a parcel the moment it is registered, so the landowner sees
 * NDVI / NDMI on day one instead of waiting up to six hours for the next
 * `poll_satellite` wake-up. It is that same run narrowed to the one parcel: the
 * parcel has no satellite status yet, so it is due; the run marks it a success
 * (or a retry) exactly as the schedule would, and from then on the weekly
 * routine and its 6-hour retry take over unchanged.
 *
 * Started by the server on registration, never by a user button (CON-8), and
 * bounded by the plan's parcel limit. Honours the admin switch that turns the
 * satellite job off. Never throws: registering the parcel has already succeeded.
 */
async function scanNewParcel(parcelId, { provider = null, now = new Date() } = {}) {
  try {
    if (!(await settings.get('satellite_job_enabled'))) {
      return { processed: 0, skipped: 'switched off by an admin', flag: 'satellite_job_enabled' };
    }
    return await pollSatellite({ provider, now, parcelIds: [parcelId], limit: 1 });
  } catch (err) {
    console.error(`[satellite] first scan of parcel ${parcelId} failed:`, err.message);
    return { processed: 0, failed: 1, errors: [{ parcelId, message: err.message }] };
  }
}

module.exports = {
  pollSatellite, processParcel, scanNewParcel, serviceProvider, DEFAULTS, EARTH_SEARCH_DEFAULTS,
};
