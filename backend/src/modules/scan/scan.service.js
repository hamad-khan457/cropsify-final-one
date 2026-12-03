const repo = require('./scan.repository');
const { assertParcelAccess, resolveAccess, accessibleParcelIds } = require('../parcels/parcel.access');
const { agroRequest, recommendToken } = require('../../utils/agro.client');

/**
 * Prevention lists per model label, generated from
 * ml/knowledge/crop_pest_disease_control.csv by ml/knowledge/build_treatments.py.
 * The same table the app's treatment steps come from, so the two cannot disagree.
 */
const KNOWLEDGE = require('./disease-knowledge.json').diseases;

/**
 * Below this a scan is a guess (FR6.6) and counts as no sighting. The default
 * only: an admin sets the live value (system settings, scan_low_confidence_pct),
 * and the app reads the same setting, so the two cannot disagree.
 */
const LOW_CONFIDENCE_BELOW = 60;

/** How many seasons of one kind the recurrence insight looks back over. */
const INSIGHT_SEASONS = 4;

/** The model's crop names where the agro knowledge base spells them differently. */
const AGRO_CROP_IDS = { rice: ['rice_basmati', 'rice_coarse'], chili: ['chilli'] };

function notFound(what = 'Scan') {
  return Object.assign(new Error(`${what} not found`), { statusCode: 404 });
}

function invalid(message, field) {
  const err = new Error(message);
  err.statusCode = 422;
  if (field) err.errors = [{ field, message }];
  return err;
}

// ── Persist an on-device scan result ────────────────────────────────────────────
// Inference now runs on the phone (TFLite); this just records the result the
// phone already computed so it shows up in scan history.
async function submitScan(userId, parcelId, crop, result) {
  const { disease, rawLabel, confidence, status, top5, taskId, cropMismatch } = result;

  // parcelId is client-supplied, so it is checked like every other parcel-scoped
  // write. Without this a caller could file a scan against a stranger's land and
  // have it appear in that owner's parcel history. A scan needs no more than read
  // access — a view_only manager reporting disease is exactly the intended use.
  if (parcelId) await assertParcelAccess(userId, parcelId, 'read');

  // The task this scan answers (a satellite task's "scan this zone"). It must be
  // a task on the same parcel — never a way to write onto someone else's task.
  let forTask = null;
  if (taskId) {
    if (!parcelId) throw invalid('A scan for a task needs the task\'s parcel', 'parcelId');
    forTask = await require('../tasks/task.service').findTaskForScan(taskId);
    if (!forTask || forTask.parcel_id !== parcelId) {
      throw invalid('That task is not on this parcel', 'taskId');
    }
  }

  const saved = await repo.create({
    userId,
    parcelId,
    crop,
    disease,
    rawLabel,
    confidence,
    status,
    top5,
    taskId: forTask?.id,
  });

  // Agent 1 (ER27): a confident danger result raises the risk, the treatment
  // task and the landowner's alert. It never throws, and returns null when it
  // did nothing. Required here, not at the top: the agent reaches the task
  // service, which reaches back into this module.
  const agent = await require('../agents/agents.disease').onScanRecorded(
    { ...saved, user_id: userId, parcel_id: parcelId || null, disease, raw_label: rawLabel,
      confidence, status, crop: crop || null, top5: top5 || [] },
    { cropMismatch: cropMismatch === true, forTask },
  );

  // Echo back the request's own numeric values rather than the persisted row —
  // pg returns DECIMAL columns as strings, and the mobile client expects a number.
  return {
    id:         saved.id,
    disease,
    raw_label:  rawLabel,
    confidence,
    status,
    top5:       top5 || [],
    created_at: saved.created_at,
    // What the disease agent did, so the phone does not offer a second task.
    agent,
  };
}

/**
 * The caller's own scans, or — with a parcel — every scan filed against that
 * parcel, by anyone. A scan is a person's observation, so the personal feed stays
 * personal; the parcel's record is where shared evidence is read.
 */
async function getHistory(userId, { parcelId } = {}) {
  if (parcelId) {
    await assertParcelAccess(userId, parcelId, 'read');
    return repo.findAllByParcel(parcelId);
  }
  return repo.findAllByUser(userId);
}

/**
 * A scan the caller may see: their own, or one filed against a parcel they can
 * reach at `capability`. Anything else is 404, never 403.
 */
async function loadScan(userId, scanId, capability = 'read') {
  const scan = await repo.findByIdDetailed(scanId);
  if (!scan) throw notFound();
  if (scan.parcel_id) {
    const access = await resolveAccess(userId, scan.parcel_id);
    if (!access) {
      if (scan.user_id === userId && capability === 'read') return scan;
      throw notFound();
    }
    if (capability !== 'read' && !access.can(capability)) {
      throw Object.assign(
        new Error(`Your access to this parcel is ${access.permissionLevel.replace('_', ' ')}`),
        { statusCode: 403 },
      );
    }
    return scan;
  }
  if (scan.user_id !== userId) throw notFound();
  return scan;
}

async function getScanById(id, userId) {
  const { user_id: _owner, ...scan } = await loadScan(userId, id, 'read');
  return scan;
}

// ── Treatment record (FE-5) ─────────────────────────────────────────────────────

/**
 * Record what was applied against a scan. The parcel comes from the scan and the
 * time from the database clock; neither is taken from the request.
 *
 * Recording work done on the land needs write access, as any other field record
 * does. A treatment needs a parcel: one against nobody's land is not a record
 * anyone else could check.
 */
async function recordTreatment(userId, scanId, { method, product, doseText, notes, taskId }) {
  const scan = await loadScan(userId, scanId, 'write');
  if (!scan.parcel_id) {
    throw invalid('File this scan against a parcel before recording a treatment for it');
  }

  if (taskId) {
    const taskService = require('../tasks/task.service');
    const task = await taskService.findTaskForScan(taskId);
    // The task must be the one raised from this scan — otherwise "applied through
    // the task" would point at unrelated work.
    if (!task || task.scan_id !== scan.id) {
      throw invalid('That task was not raised from this scan', 'taskId');
    }
  }

  return repo.createTreatment({
    scanId: scan.id,
    parcelId: scan.parcel_id,
    appliedBy: userId,
    method,
    product: product?.trim() || null,
    doseText: doseText?.trim() || null,
    notes: notes?.trim() || null,
    taskId: taskId || null,
  });
}

/**
 * Rate how well a treatment worked, optionally against a new scan of the same
 * spot and with a photo the rater chose to upload.
 *
 * Read access is enough: like a scan, a rating is an observation, and the
 * view_only manager walking the field is the person best placed to make it.
 */
async function addFollowUp(userId, treatmentId, { effectiveness, followUpScanId, photoId, notes }) {
  const treatment = await repo.findTreatmentById(treatmentId);
  if (!treatment) throw notFound('Treatment');
  if (!(await resolveAccess(userId, treatment.parcel_id))) throw notFound('Treatment');

  if (followUpScanId) {
    const later = await repo.findById(followUpScanId);
    if (!later || later.parcel_id !== treatment.parcel_id) {
      throw invalid('The follow-up scan must be on the same parcel', 'followUpScanId');
    }
    if (later.id === treatment.scan_id) {
      throw invalid('The follow-up must be a new scan, not the one that was treated', 'followUpScanId');
    }
  }

  if (photoId) {
    const attachmentRepo = require('../attachments/attachment.repository');
    const photo = await attachmentRepo.findById(photoId);
    if (!photo || photo.uploaded_by !== userId || photo.kind !== 'treatment_photo') {
      throw invalid('Upload the photo as a treatment_photo first', 'photoId');
    }
  }

  return repo.createFollowUp({
    treatmentId,
    followUpScanId: followUpScanId || null,
    effectiveness: Number(effectiveness),
    photoId: photoId || null,
    notes: notes?.trim() || null,
    ratedBy: userId,
  });
}

/** Anyone who can read the parcel a treatment photo was filed on may see it. */
async function canSeeTreatmentPhoto(userId, attachmentId) {
  const parcelIds = await repo.parcelsForTreatmentPhoto(attachmentId);
  for (const parcelId of parcelIds) {
    if (await resolveAccess(userId, parcelId)) return true;
  }
  return false;
}

// ── Seasons and recurrence (insights) ───────────────────────────────────────────

/**
 * The cropping season a moment falls in, by Karachi time — the same rule the
 * finance module names budgets with. Rabi runs October to March and spans two
 * years ("Rabi 2025-26"); Kharif runs April to September ("Kharif 2026").
 */
function seasonOf(date) {
  const parts = Object.fromEntries(new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Karachi', year: 'numeric', month: 'numeric',
  }).formatToParts(new Date(date)).map((p) => [p.type, p.value]));
  const year = Number(parts.year);
  const month = Number(parts.month);

  if (month >= 4 && month <= 9) return { type: 'Kharif', startYear: year, label: `Kharif ${year}` };
  const start = month >= 10 ? year : year - 1;
  return { type: 'Rabi', startYear: start, label: `Rabi ${start}-${String(start + 1).slice(-2)}` };
}

const isSighting = (s, threshold = LOW_CONFIDENCE_BELOW) => s.status !== 'healthy' && s.confidence >= threshold;

function dayLabel(date) {
  return new Date(date).toLocaleDateString('en-GB', {
    timeZone: 'Asia/Karachi', day: 'numeric', month: 'short', year: 'numeric',
  });
}

/**
 * Group one parcel's scans into disease × season-kind recurrences.
 *
 * The denominator is seasons in which the parcel was actually scanned, not
 * calendar seasons: "3 of the last 4" must not count a season nobody looked at as
 * a season without disease. Low-confidence and healthy scans still mark a season
 * as looked at; only confident detections count as sightings.
 */
function recurrencesForParcel(scans, threshold = LOW_CONFIDENCE_BELOW) {
  const observed = { Rabi: new Map(), Kharif: new Map() }; // label -> startYear
  const byDisease = new Map(); // `${raw_label}|${type}` -> group

  for (const s of scans) {
    const season = seasonOf(s.created_at);
    observed[season.type].set(season.label, season.startYear);
    if (!isSighting(s, threshold)) continue;

    const key = `${s.raw_label}|${season.type}`;
    const g = byDisease.get(key) || {
      parcelId: s.parcel_id, parcelName: s.parcel_name, rawLabel: s.raw_label,
      crop: s.crop || s.raw_label.split('__')[0], seasonType: season.type,
      seasonsSeen: new Set(), scanCount: 0, lastSeenAt: null, disease: s.disease,
      lastConfidence: null,
    };
    g.seasonsSeen.add(season.label);
    g.scanCount += 1;
    g.lastSeenAt = s.created_at; // scans arrive oldest first
    g.disease = s.disease;
    g.lastConfidence = s.confidence;
    byDisease.set(key, g);
  }

  const out = [];
  for (const g of byDisease.values()) {
    const window = [...observed[g.seasonType].entries()]
      .sort((a, b) => b[1] - a[1])
      .slice(0, INSIGHT_SEASONS)
      .map(([label]) => label);
    const seen = window.filter((label) => g.seasonsSeen.has(label));
    if (!seen.length) continue; // only seen before the window

    const summary = window.length === 1
      ? `${g.disease} seen in ${window[0]}, the only ${g.seasonType} season scanned on ${g.parcelName} so far`
      : `${g.disease} seen in ${seen.length} of the last ${window.length} ${g.seasonType} seasons `
        + `scanned on ${g.parcelName}`;

    out.push({
      parcel_id: g.parcelId,
      parcel_name: g.parcelName,
      raw_label: g.rawLabel,
      disease: g.disease,
      crop: g.crop,
      season_type: g.seasonType,
      seen_in: seen.length,
      of_last: window.length,
      seasons: seen,
      scan_count: g.scanCount,
      last_seen_at: g.lastSeenAt,
      last_confidence: g.lastConfidence,
      recurring: seen.length >= 2,
      summary,
    });
  }
  return out.sort((a, b) => (b.seen_in - a.seen_in)
    || (new Date(b.last_seen_at) - new Date(a.last_seen_at)));
}

async function parcelsInScope(userId, parcelId) {
  if (parcelId) {
    await assertParcelAccess(userId, parcelId, 'read');
    return [parcelId];
  }
  return accessibleParcelIds(userId);
}

/** Recurring disease per parcel and season kind, derived from the stored scans. */
async function insights(userId, { parcelId } = {}) {
  const parcelIds = await parcelsInScope(userId, parcelId);
  const scans = await repo.scansForParcels(parcelIds);

  const byParcel = new Map();
  for (const s of scans) {
    if (!byParcel.has(s.parcel_id)) byParcel.set(s.parcel_id, []);
    byParcel.get(s.parcel_id).push(s);
  }
  const threshold = await require('../settings/settings.service').get('scan_low_confidence_pct');
  return [...byParcel.values()].flatMap((parcelScans) => recurrencesForParcel(parcelScans, threshold));
}

// ── Preventive recommendations (FE-6) ───────────────────────────────────────────

/** Rotation rules for growing `crop` straight after itself, from the agro service. */
async function agroSameCropRules(crop) {
  const ids = AGRO_CROP_IDS[crop] || [crop];
  for (const id of ids) {
    const { data } = await agroRequest('GET', '/rotation-rules', {
      token: recommendToken(),
      query: { previous_crop_id: id, next_crop_id: id },
      timeoutMs: 5000,
    });
    if (Array.isArray(data) && data.length) return data;
  }
  return [];
}

/**
 * Prevention advice from the parcel's own disease history, each item carrying the
 * fact that put it there.
 *
 *  - For every disease confidently detected on the parcel: that disease's
 *    prevention steps from the knowledge table.
 *  - When it recurred (two or more seasons of the same kind): the knowledge
 *    base's rotation rule against planting the crop straight after itself.
 *
 * No history, no advice. There is deliberately no generic fallback list: advice
 * that is not about this parcel is not what this endpoint promises.
 *
 * @param {{ rotationRules?: (crop: string) => Promise<object[]> }} [deps]
 *        the rotation lookup; tests pass a stub, the API asks the agro service.
 */
async function prevention(userId, { parcelId } = {}, { rotationRules = agroSameCropRules } = {}) {
  const recurrences = await insights(userId, { parcelId });
  const items = [];
  const limitations = [];

  // One entry per parcel × disease, from its strongest recurrence.
  const strongest = new Map();
  for (const r of recurrences) {
    const key = `${r.parcel_id}|${r.raw_label}`;
    const current = strongest.get(key);
    if (!current || r.seen_in > current.seen_in) strongest.set(key, r);
  }

  const rotationCache = new Map();
  let rotationUnavailable = false;

  for (const r of strongest.values()) {
    const knowledge = KNOWLEDGE[r.raw_label];
    const basis = r.recurring
      ? r.summary
      : `${r.disease} detected on ${r.parcel_name} on ${dayLabel(r.last_seen_at)} `
        + `(${Math.round(r.last_confidence)}% confidence)`;
    const base = {
      parcel_id: r.parcel_id, parcel_name: r.parcel_name, raw_label: r.raw_label,
      disease: r.disease, recurring: r.recurring, basis,
    };

    if (!knowledge || !knowledge.prevention.length) {
      limitations.push(`No prevention guidance is stored for ${r.disease}.`);
    } else {
      for (const text of knowledge.prevention) {
        items.push({
          ...base,
          kind: 'prevention',
          text,
          source: `Cropsify pest & disease table, record ${knowledge.record_id}`
            + (knowledge.crop_specific ? '' : ` (general entry from ${knowledge.source_crop})`),
        });
      }
    }

    if (!r.recurring || rotationUnavailable) continue;
    try {
      if (!rotationCache.has(r.crop)) rotationCache.set(r.crop, await rotationRules(r.crop));
      const rule = rotationCache.get(r.crop)
        .find((x) => x.verdict === 'blocked' || x.verdict === 'discouraged');
      if (rule) {
        items.push({
          ...base,
          kind: 'rotation',
          text: `${rule.verdict === 'blocked' ? 'Do not plant' : 'Avoid planting'} ${r.crop} straight `
            + `after ${r.crop} on this parcel: ${rule.reason}.`,
          source: rule.source,
        });
      }
    } catch (err) {
      rotationUnavailable = true;
      limitations.push('Rotation advice is missing: the crop knowledge service could not be reached.');
    }
  }

  return { items, limitations };
}

module.exports = {
  submitScan,
  getHistory,
  getScanById,
  recordTreatment,
  addFollowUp,
  canSeeTreatmentPhoto,
  insights,
  prevention,
  seasonOf,
  loadScan,
  LOW_CONFIDENCE_BELOW,
};
