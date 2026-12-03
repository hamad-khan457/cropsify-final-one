/**
 * Agent 4 — satellite recovery verification (GOAL #1 "evidence, not trust";
 * BO-4; M3 FE-5's "resolution status").
 *
 * The satellite job raises a risk and an investigation task for a stressed
 * patch. Until now, once someone closed it — the landowner resolving the entry,
 * or approving the manager's task — nothing ever checked the claim against the
 * next satellite pass. A patch still stressed a week later came back as an
 * unrelated new risk, and a patch that truly recovered stayed open until a
 * person remembered to close it.
 *
 * This agent reads the first clear pass after the closing and measures the same
 * patch (agents.repository.measurePatch). One verdict per risk, append-only:
 *
 *   recovered      the patch's NDVI is back to the healthy line (STRESS_NDVI,
 *                  0.40 — the satellite service's own threshold), or it no
 *                  longer stands out from the rest of the field (within
 *                  BLEND_MARGIN of it — the same contrast idea ER10's
 *                  confirmation uses). A risk still open (task approved) is
 *                  closed by the system, with the figures in the note.
 *   not_recovered  neither. The landowner is told the fix did not hold; if the
 *                  satellite job has not already re-raised the patch, a
 *                  follow-up entry and a re-check task go to the manager.
 *   unreadable     too few clear pixels over the patch, or no crop in the
 *                  ground on that pass — a bare field after harvest reads as
 *                  stress everywhere, and calling that "not recovered" would be
 *                  a confident wrong answer (GOAL "degrade honestly").
 *
 * Cloudy passes are never read: only status 'usable' scenes count, so a
 * cloudy month simply waits. Older than MAX_AGE_DAYS the claim is left alone.
 */
const repo = require('./agents.repository');
const riskService = require('../risks/risk.service');
const satelliteService = require('../satellite/satellite.service');
const notifications = require('../notifications/notification.service');
const { managersOfParcel } = require('../parcels/parcel.access');

/** The satellite service's healthy line (ml/satellite-service rules.STRESS_NDVI). */
const HEALTHY_NDVI = satelliteService.STRESS_NDVI;
/** "No longer stands out": the patch within this much NDVI of the rest of the field. */
const BLEND_MARGIN = 0.05;
/** Fewer clear pixels than DBSCAN needs to call something a zone is not a reading. */
const MIN_PIXELS = 4;
/** A claim older than this is about a different stage of the crop. */
const MAX_AGE_DAYS = 60;
/** The re-check is due two days out: soon, but a walk, not an emergency. */
const RECHECK_DUE_DAYS = 2;

const DAY_MS = 24 * 60 * 60 * 1000;
const r2 = (v) => (v == null ? null : Math.round(Number(v) * 100) / 100);

/**
 * The verdict from the measurements. Pure, so the thresholds are tested on their own.
 * @returns {{ outcome: 'recovered'|'not_recovered'|'unreadable', reason: string }}
 */
function judge(m) {
  if (!m || m.patch_pixels < MIN_PIXELS || m.patch_ndvi == null) {
    return { outcome: 'unreadable',
             reason: `Only ${m?.patch_pixels || 0} clear pixel(s) over the patch on this pass — `
               + 'too few to read.' };
  }
  const patch = r2(m.patch_ndvi);
  const rest = m.rest_pixels >= MIN_PIXELS ? r2(m.rest_ndvi) : null;
  const was = m.baseline_ndvi == null ? '' : ` (was ${r2(m.baseline_ndvi)} when flagged)`;

  if (m.patch_ndvi >= HEALTHY_NDVI) {
    return { outcome: 'recovered',
             reason: `Patch NDVI ${patch}${was} is back above the healthy line of ${HEALTHY_NDVI}.` };
  }
  if (rest != null && m.patch_ndvi >= m.rest_ndvi - BLEND_MARGIN) {
    return { outcome: 'recovered',
             reason: `Patch NDVI ${patch}${was} no longer stands out from the rest of the field `
               + `(${rest}).` };
  }
  return { outcome: 'not_recovered',
           reason: `Patch NDVI ${patch}${was} is still below the healthy line of ${HEALTHY_NDVI}`
             + (rest != null ? ` and below the rest of the field (${rest}).` : '.') };
}

async function verifyOne(c, { now }) {
  const scene = await repo.firstUsableSceneAfter(c.parcel_id, c.closed_at);
  if (!scene) return 'waiting'; // no clear pass since; the next run looks again

  const base = { riskId: c.id, parcelId: c.parcel_id, sceneId: scene.id,
                 sceneDate: scene.acquired_on, closedAt: c.closed_at };

  // Is there a crop in the ground to read? A completed season still counts up
  // to its harvest date; after it, or with no season at all, the field may be bare.
  const plan = await repo.planOn(c.parcel_id, scene.acquired_on);
  if (!plan) {
    await repo.insertVerification({ ...base, outcome: 'unreadable',
      reason: `No crop on the season calendar on ${scene.acquired_on} — a bare or harvested field `
        + 'cannot show whether the patch recovered.' });
    return 'unreadable';
  }

  const m = await repo.measurePatch(c.id, scene.id);
  const verdict = judge(m);
  const figures = { baselineNdvi: m?.baseline_ndvi, patchNdvi: m?.patch_ndvi,
                    restNdvi: m?.rest_pixels >= MIN_PIXELS ? m?.rest_ndvi : null,
                    patchPixels: m?.patch_pixels };

  if (verdict.outcome === 'unreadable') {
    await repo.insertVerification({ ...base, ...figures, ...verdict });
    return 'unreadable';
  }

  const managers = await managersOfParcel(c.parcel_id);
  const audience = [c.owner_id, ...managers];

  if (verdict.outcome === 'recovered') {
    const saved = await repo.insertVerification({ ...base, ...figures, ...verdict });
    if (!saved) return 'claimed'; // another run got there first
    if (c.status === 'open' || c.status === 'assigned') {
      await riskService.resolveBySystem(c.id,
        `Recovery confirmed by satellite on ${scene.acquired_on}: ${verdict.reason}`);
    }
    await notifications.notifyMany(audience, 'satellite_verified', {
      title: `${c.parcel_name}: the stressed patch has recovered`,
      body: `Clear pass of ${scene.acquired_on}. ${verdict.reason}`,
      entityType: 'risk',
      entityId: c.id,
    });
    return 'recovered';
  }

  // Not recovered. If the satellite job already re-raised this patch on a later
  // pass, that open entry is the follow-up — the manager is not sent twice.
  const existing = await repo.openRiskOverPatch(c.parcel_id, c.id);
  let followUp = existing;
  if (!existing) {
    followUp = await riskService.recordAndAssign({
      parcelId: c.parcel_id,
      source: 'agent',
      riskType: 'not_recovered',
      severity: 'high',
      headline: `Patch marked fixed is still stressed — ${c.parcel_name}`.slice(0, 200),
      detail: verdict.reason,
      details: { previousRiskId: c.id, sceneDate: scene.acquired_on, closedAt: c.closed_at,
                 ...figures },
      actionTaken: managers.length
        ? 'Landowner told; re-check task assigned to the parcel\'s manager.'
        : 'Landowner told; re-check task created, but no manager is assigned yet.',
      dedupeKey: `verify:${c.id}`,
    }, {
      taskTitle: 'Re-check the stressed patch',
      taskInstructions: `This patch was marked fixed on ${new Date(c.closed_at).toDateString()}, `
        + `but the satellite pass of ${scene.acquired_on} still shows it stressed. ${verdict.reason}\n`
        + 'Go back to it (the earlier task has the map link), find what the first fix missed, and '
        + 'scan the leaves for disease.',
      priority: 'high',
      dueAt: new Date(now.getTime() + RECHECK_DUE_DAYS * DAY_MS),
      // tasks.source has no 'agent'; this is satellite work.
      taskSource: 'satellite',
    });
    // Later passes over the patch join the follow-up instead of raising a third task.
    if (followUp) await satelliteService.adoptZones(scene.id, c.id, followUp.id);
  }

  const saved = await repo.insertVerification({ ...base, ...figures, ...verdict,
                                                followUpRiskId: followUp?.id || null });
  if (!saved) return 'claimed';
  await notifications.notifyMany(audience, 'satellite_anomaly', {
    title: `${c.parcel_name}: a patch marked fixed is still stressed`,
    body: `Clear pass of ${scene.acquired_on}. ${verdict.reason}`
      + (existing ? ' It is already open again as a new satellite risk.' : ''),
    entityType: 'risk',
    entityId: followUp?.id || c.id,
  });
  return 'not_recovered';
}

async function verifySatelliteRecoveries({ now = new Date(), parcelIds = null } = {}) {
  const candidates = await repo.verificationCandidates({ maxAgeDays: MAX_AGE_DAYS, parcelIds });
  const result = { candidates: candidates.length, recovered: 0, not_recovered: 0, unreadable: 0,
                   waiting: 0, claimed: 0, failed: 0, errors: [] };
  for (const c of candidates) {
    try {
      const outcome = await verifyOne(c, { now });
      result[outcome] += 1;
    } catch (err) {
      result.failed += 1;
      result.errors.push({ riskId: c.id, message: err.message });
    }
  }
  return result;
}

module.exports = {
  verifySatelliteRecoveries, judge,
  HEALTHY_NDVI, BLEND_MARGIN, MIN_PIXELS, MAX_AGE_DAYS,
};
