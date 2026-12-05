/**
 * Satellite crop monitoring (Module 3) — the Node side.
 *
 * The analysis itself — what counts as stressed, how severe, the likely cause,
 * whether a zone is worth a manager's trip — runs in the satellite microservice
 * (ml/satellite-service, app/pipeline/rules.py). What stays here is step 7, the
 * investigation task a confirmed zone sends to the manager, and the read side,
 * which serves what the scheduled job stored; nothing in this module fetches
 * imagery on a client's request (CON-8).
 */
const repo = require('./satellite.repository');
const { assertParcelAccess } = require('../parcels/parcel.access');
const billing = require('../billing/billing.service');

/**
 * The stress boundary the map's legend shows (ER9, FR2.2). The decision itself is
 * made in the satellite service (rules.STRESS_NDVI); this is the figure the app
 * labels its colours with, and must say the same.
 */
const STRESS_NDVI = 0.40;

/** FR2.2 says badges update weekly; two missed weeks is stale. */
const STALE_AFTER_DAYS = 14;

const DUE_DAYS = { critical: 1, high: 2, medium: 4 };

function notFound(what = 'Zone') {
  return Object.assign(new Error(`${what} not found`), { statusCode: 404 });
}

const num = (v) => (v === null || v === undefined ? null : Number(v));

// ---------------------------------------------------------------------------
// Step 7 — the investigation task
// ---------------------------------------------------------------------------

/**
 * FE-4: one tap from the task to navigation. A directions link, not a search
 * link: search only drops a pin, and the manager then has to find the route
 * button; `dir` opens turn-by-turn from wherever the phone is.
 */
function mapsUrl(lat, lng) {
  return `https://www.google.com/maps/dir/?api=1&destination=${lat.toFixed(6)},${lng.toFixed(6)}`;
}

/**
 * The investigation task for a confirmed zone (FE-3, ER10). `zone` is the
 * satellite service's verdict, including its `causeExplanation`.
 */
function investigationTask(zone, { parcelName, acquiredOn, now = new Date() }) {
  const facts = [
    `Area: ${zone.areaHa.toFixed(2)} ha`,
    `NDVI ${zone.meanNdvi.toFixed(2)}`
      + (zone.restMeanNdvi !== null ? ` (rest of parcel ${zone.restMeanNdvi.toFixed(2)})` : ''),
  ];
  if (zone.ndviDropPct !== null) {
    facts.push(`down ${Math.round(zone.ndviDropPct)}% since ${zone.prevAcquiredOn}`);
  }

  const dueAt = new Date(now.getTime() + DUE_DAYS[zone.severity] * 86400000);
  return {
    taskTitle: `Inspect ${zone.areaHa.toFixed(2)} ha stressed patch — ${parcelName}`.slice(0, 200),
    taskInstructions: [
      `The satellite pass on ${acquiredOn} found a ${zone.severity} stressed patch.`,
      facts.join(' · '),
      `Likely cause: ${zone.causeExplanation}`,
      `Location: ${zone.lat.toFixed(6)}, ${zone.lng.toFixed(6)} — ${mapsUrl(zone.lat, zone.lng)}`,
      'Photograph the affected plants with Crop Scan and attach the photos to this task.',
    ].join('\n'),
    priority: zone.severity === 'medium' ? 'medium' : 'high',
    dueAt,
  };
}

// ---------------------------------------------------------------------------
// Read side
// ---------------------------------------------------------------------------

function shapeScene(row) {
  if (!row) return null;
  return {
    ...row,
    cloud_pct: num(row.cloud_pct),
    ndvi_mean: num(row.ndvi_mean),
    ndvi_min: num(row.ndvi_min),
    ndvi_max: num(row.ndvi_max),
    ndmi_mean: num(row.ndmi_mean),
    stressed_pct: num(row.stressed_pct),
    edge_trim_m: num(row.edge_trim_m),
  };
}

function shapeZone(row) {
  const lat = Number(row.lat);
  const lng = Number(row.lng);
  return {
    ...row,
    lat,
    lng,
    area_ha: num(row.area_ha),
    mean_ndvi: num(row.mean_ndvi),
    mean_ndmi: num(row.mean_ndmi),
    prev_mean_ndvi: num(row.prev_mean_ndvi),
    ndvi_drop_pct: num(row.ndvi_drop_pct),
    rest_mean_ndvi: num(row.rest_mean_ndvi),
    maps_url: mapsUrl(lat, lng),
    // FR3.4's badge: true only when a task really exists, not when one was meant to.
    investigation_task: Boolean(row.task_id),
  };
}

const daysSince = (date, now = new Date()) => Math.floor(
  (now.getTime() - new Date(date).getTime()) / 86400000,
);

/**
 * The health map for one parcel (FR3.1–FR3.4).
 *
 * Served from the latest *usable* pass, with the reasons it might not be today's
 * field spelled out in `limitations` — a newer pass lost to cloud, a run that
 * failed, or simply age. The map is honest about what it is, not just what it shows.
 */
async function parcelHealth(userId, parcelId, { includePixels = true, now = new Date() } = {}) {
  const access = await assertParcelAccess(userId, parcelId, 'read');
  // The parcel's owner's plan decides — a manager sees what the landowner pays for.
  await billing.assertWithinLimit(access.ownerId, 'satellite');

  const [monitoring, usable, latestPass] = await Promise.all([
    repo.monitoringStatus(parcelId),
    repo.latestScene(parcelId, { status: 'usable', withPixels: includePixels }),
    repo.latestScene(parcelId),
  ]);
  const zones = usable ? (await repo.zonesForScene(usable.id)).map(shapeZone) : [];

  const ageDays = usable ? daysSince(usable.acquired_on, now) : null;
  const stale = ageDays !== null && ageDays > STALE_AFTER_DAYS;

  const limitations = [];
  if (!monitoring?.has_boundary) {
    limitations.push('Draw this parcel\'s boundary to start satellite monitoring.');
  } else if (!monitoring.status) {
    // A new parcel's first scan starts when it is registered (scanNewParcel);
    // if the imagery service was down, the next scheduled run picks it up.
    limitations.push('The first satellite scan of this parcel is under way — check back in a few minutes.');
  }
  if (latestPass && latestPass.status === 'cloudy'
      && (!usable || latestPass.acquired_on > usable.acquired_on)) {
    limitations.push(`The latest pass (${latestPass.acquired_on}) was `
      + `${Math.round(num(latestPass.cloud_pct))}% cloud-covered, so it cannot show the field.`);
  }
  if (stale) {
    limitations.push(`This map is ${ageDays} days old — no clear pass since.`);
  }
  if (monitoring?.status === 'retry') {
    limitations.push('The last satellite update failed; it is retried automatically.');
  }
  // LI-8 always applies, so it is always said.
  limitations.push('10 m pixels: problems affecting single plants, or smaller than about half '
    + 'an acre, will not show.');

  return {
    parcelId,
    hasData: Boolean(usable),
    monitoring: monitoring && monitoring.status ? {
      status: monitoring.status,
      last_success_at: monitoring.last_success_at,
      last_acquired_on: monitoring.last_acquired_on,
    } : null,
    scene: shapeScene(usable),
    latest_pass: latestPass ? {
      acquired_on: latestPass.acquired_on,
      status: latestPass.status,
      cloud_pct: num(latestPass.cloud_pct),
    } : null,
    age_days: ageDays,
    stale,
    zones,
    thresholds: { stressed_below: STRESS_NDVI, healthy_from: 0.6 },
    limitations,
  };
}

/** NDVI over time for one parcel — every pass, cloudy ones included and marked. */
async function history(userId, parcelId, { limit = 26 } = {}) {
  const access = await assertParcelAccess(userId, parcelId, 'read');
  await billing.assertWithinLimit(access.ownerId, 'satellite');
  return (await repo.sceneHistory(parcelId, limit)).map(shapeScene);
}

/** One zone in full (FR3.3): area, drop, cause, and what the system did about it. */
async function getZone(userId, zoneId) {
  const zone = await repo.findZone(zoneId);
  if (!zone) throw notFound();
  await assertParcelAccess(userId, zone.parcel_id, 'read');
  // Written by the satellite service when the zone was drawn (migration 031).
  return shapeZone(zone);
}

/** FR2.2's badge bands, the same the parcel cards use. */
const HEALTHY_FROM = 0.6;
const band = (ndvi) => (ndvi >= HEALTHY_FROM ? 'healthy' : ndvi >= STRESS_NDVI ? 'moderate' : 'stressed');

/**
 * Satellite health across these parcels, for the morning briefing (FE-2): how many
 * are healthy, moderate or stressed by their latest NDVI, the weakest one, and how
 * old the freshest reading is. Null when none has been measured yet, so the
 * briefing says nothing rather than implying the crops are fine.
 */
async function healthSummary(parcelIds, { now = new Date() } = {}) {
  const rows = await repo.parcelNdvi(parcelIds);
  if (!rows.length) return null;
  const counts = { healthy: 0, moderate: 0, stressed: 0 };
  for (const r of rows) counts[band(Number(r.ndvi_score))] += 1;
  const worst = rows[0];
  return {
    measured: rows.length,
    ...counts,
    worst: { parcelId: worst.id, name: worst.name, ndvi: Number(worst.ndvi_score),
             band: band(Number(worst.ndvi_score)) },
    newestAgeDays: Math.min(...rows.map((r) => daysSince(r.ndvi_observed_on, now))),
  };
}

/**
 * Hand a scene's unclaimed zones over the patch of `fromRiskId` to `toRiskId`
 * (the recovery agent's follow-up). Later passes over the same patch then join
 * that open entry, as any persisting patch does, instead of raising a third
 * task. Zones already filed under another entry are left where they are.
 *
 * @returns {Promise<number>} zones linked
 */
async function adoptZones(sceneId, fromRiskId, toRiskId) {
  return repo.adoptZones(sceneId, fromRiskId, toRiskId);
}

module.exports = {
  mapsUrl, investigationTask, parcelHealth, history, getZone, healthSummary, adoptZones,
  STRESS_NDVI, STALE_AFTER_DAYS, HEALTHY_FROM,
};
