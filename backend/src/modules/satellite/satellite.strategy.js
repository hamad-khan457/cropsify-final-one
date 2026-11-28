/**
 * The satellite strategy, step by step. One implementation, used by both the
 * scheduled job (satellite.jobs.js) and the manual run (satellite-run.js), so
 * what is tried by hand is exactly what runs on the schedule.
 *
 *   1  Boundary from PostGIS                      satellite.repository  (SQL, here)
 *   2  Trim the edges inwards                     satellite.repository  (SQL, here)
 *   3  NDVI and NDMI per pixel, inside the trim   ┐
 *   4  Remove the healthy pixels                  │ the satellite microservice,
 *   5  DBSCAN model → clusters and centroids      │ ml/satellite-service
 *   6  Compare with the rest of the field and     │ (POST /api/v1/analyse)
 *      with the last pass                         ┘
 *   7  Investigation task for the manager, sent to the centroid      (here)
 *
 * Steps 3–6 are analysis and live in the ML microservice (SRS: ML services are
 * microservice-based). Steps 1–2 need the database and step 7 is a business
 * action — a task, a Risk Log entry, a notification — so they stay here.
 *
 * Step 6 runs before step 7 on purpose: the comparison decides whether a zone is
 * worth a trip. A field that is low everywhere (bare soil, a fresh sowing) is one
 * big cluster every week, and sending a manager to it each time would teach them
 * to ignore satellite tasks.
 *
 * Normally the service also fetches the imagery: Node sends the trimmed boundary
 * and a date window, and gets back every pass already analysed. Passes can still
 * be supplied instead (`passes`) — a provider run here, or the tests' synthetic
 * imagery.
 *
 * The service is stateless, so the one thing it cannot know — the last usable
 * pass before this batch — is loaded here (`loadPrevious`) and sent with it.
 */
// Not destructured: the tests stand in for the transport on the module.
const client = require('../../utils/satellite.client');
const rules = require('./satellite.service');

/** Step 2 default. Half a 10 m pixel: drops pixels that are mostly outside the field. */
const DEFAULT_EDGE_TRIM_M = Number(process.env.SATELLITE_EDGE_TRIM_M ?? 5);

const STEPS = [
  { n: 1, name: 'Boundary from PostGIS' },
  { n: 2, name: 'Trim the edges' },
  { n: 3, name: 'NDVI and NDMI per pixel' },
  { n: 4, name: 'Remove the healthy pixels' },
  { n: 5, name: 'DBSCAN model: clusters and centroids' },
  { n: 6, name: 'Compare with the rest of the field and the last pass' },
  { n: 7, name: 'Investigation task for the manager' },
];

const asPixels = (pixels) => pixels.map(([lon, lat, ndvi, ndmi]) => [lon, lat, ndvi, ndmi ?? null]);

/** Step 7: the task a confirmed zone sends to the manager — to the centroid. */
function step7(zone, { parcelName, acquiredOn, now }) {
  if (!zone.confirmed) return null;
  return rules.investigationTask(zone, { parcelName, acquiredOn, now });
}

/** One pass of the service's answer, in the shape the job and the dry run read. */
function fromService(r, original, { parcelName, now }) {
  const s3 = r.step3;
  return {
    acquiredOn: r.acquired_on,
    // Supplied passes keep their own objects; fetched ones come from the service.
    acquiredAt: original?.acquiredAt ?? (r.acquired_at ? new Date(r.acquired_at) : null),
    imageIds: original?.imageIds ?? r.image_ids,
    step3: {
      received: s3.received,
      outsideTrim: s3.outside_trim,
      pixels: s3.pixels,
      cloudPct: s3.cloud_pct,
      status: s3.status,
      stats: {
        pixelCount: s3.stats.pixel_count,
        ndviMean: s3.stats.ndvi_mean,
        ndviMin: s3.stats.ndvi_min,
        ndviMax: s3.stats.ndvi_max,
        ndmiMean: s3.stats.ndmi_mean,
        stressedPct: s3.stats.stressed_pct,
      },
    },
    step4: r.step4 && {
      threshold: r.step4.threshold,
      weakCount: r.step4.weak_count,
      removedHealthy: r.step4.removed_healthy,
    },
    step5: r.step5 && {
      model: r.step5.model,
      params: { eps: r.step5.params.eps_m, minPoints: r.step5.params.min_points,
                epsPixels: r.step5.params.eps_pixels },
      clustersFound: r.step5.clusters_found,
      noise: r.step5.noise,
      tooSmall: r.step5.too_small,
      minZoneHa: r.step5.min_zone_ha,
    },
    zones: r.zones.map((z) => {
      const zone = {
        zoneNo: z.zone_no,
        modelVersion: z.model_version,
        pixels: z.pixels,
        areaHa: z.area_ha,
        pixelCount: z.pixel_count,
        lat: z.lat,
        lng: z.lng,
        meanNdvi: z.mean_ndvi,
        meanNdmi: z.mean_ndmi,
        restMeanNdvi: z.rest_mean_ndvi,
        restShare: z.rest_share,
        prevMeanNdvi: z.prev_mean_ndvi,
        prevAcquiredOn: z.prev_acquired_on,
        ndviDropPct: z.ndvi_drop_pct,
        severity: z.severity,
        likelyCause: z.likely_cause,
        causeExplanation: z.cause_explanation,
        confirmed: z.confirmed,
        confirmation: z.confirmation,
      };
      zone.task = step7(zone, { parcelName, acquiredOn: r.acquired_on, now });
      return zone;
    }),
  };
}

/**
 * Steps 3–7 for every pass of one parcel, oldest first, each compared with the
 * usable pass before it — from this batch when there is one, otherwise the one
 * `loadPrevious(date)` returns (the database, in the job).
 *
 * `passes = null` with `window: { since, until }` asks the service to fetch the
 * imagery for that window itself — the normal path. Otherwise the given passes
 * are analysed as they are.
 *
 * Throws when the satellite service cannot be reached or its imagery source
 * fails; the job then marks the parcel `retry` and nothing partial is stored.
 *
 * @param {object} parcel  a row from repository.parcelsDue / parcelForAnalysis
 *                         (steps 1 and 2 already applied: `parcel.trim`)
 */
async function analyseParcel(parcel, passes, {
  pixelSize = null, loadPrevious = async () => null, now = new Date(), window = null,
}) {
  const fetchHere = passes === null;
  if (fetchHere && !window) throw new Error('analyseParcel: give passes, or a window to fetch');
  if (!fetchHere && !passes.length) return [];

  const ordered = fetchHere ? [] : [...passes].sort((a, b) => a.acquiredOn.localeCompare(b.acquiredOn));
  // Before the oldest pass. With a window, nothing stored can fall between its
  // start and its first pass, so "before the window" is the same scene.
  const previous = await loadPrevious(fetchHere ? window.since.toISOString().slice(0, 10) : ordered[0].acquiredOn);

  const data = await client.satelliteRequest('POST', '/analyse', {
    // The service chooses the pixel size (10 m unless the parcel is large) from
    // the untrimmed area, and says which it used.
    parcel: { ring: parcel.trim.ring, area_m2: parcel.trim.areaM2, full_area_m2: parcel.area_m2, srid: parcel.srid },
    ...(pixelSize ? { pixel_size_m: pixelSize } : {}),
    ...(fetchHere
      ? { window: { since: window.since.toISOString(), until: window.until.toISOString() } }
      : { passes: ordered.map((p) => ({ acquired_on: p.acquiredOn, pixels: asPixels(p.pixels) })) }),
    previous: previous?.pixels?.length
      ? { acquired_on: previous.acquiredOn, pixels: asPixels(previous.pixels) }
      : null,
  }, { fetchesImagery: fetchHere });

  const byDate = new Map(ordered.map((p) => [p.acquiredOn, p]));
  return data.passes.map((r) => ({
    ...fromService(r, byDate.get(r.acquired_on), { parcelName: parcel.name, now }),
    pixelSize: data.pixel_size_m,
    provider: data.provider,
  }));
}

module.exports = { STEPS, DEFAULT_EDGE_TRIM_M, step7, analyseParcel };
