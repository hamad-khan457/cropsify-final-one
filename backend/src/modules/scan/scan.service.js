const repo = require('./scan.repository');
const { assertParcelAccess } = require('../parcels/parcel.access');

// ── Persist an on-device scan result ────────────────────────────────────────────
// Inference now runs on the phone (TFLite); this just records the result the
// phone already computed so it shows up in scan history.
async function submitScan(userId, parcelId, crop, result) {
  const { disease, rawLabel, confidence, status, top5 } = result;

  // parcelId is client-supplied, so it is checked like every other parcel-scoped
  // write. Without this a caller could file a scan against a stranger's land and
  // have it appear in that owner's parcel history. A scan needs no more than read
  // access — a view_only manager reporting disease is exactly the intended use.
  if (parcelId) await assertParcelAccess(userId, parcelId, 'read');

  const saved = await repo.create({
    userId,
    parcelId,
    crop,
    disease,
    rawLabel,
    confidence,
    status,
    top5,
  });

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
  };
}

function getHistory(userId) {
  return repo.findAllByUser(userId);
}

async function getScanById(id, userId) {
  const scan = await repo.findByIdAndUser(id, userId);
  if (!scan) throw Object.assign(new Error('Scan not found'), { statusCode: 404 });
  return scan;
}

module.exports = { submitScan, getHistory, getScanById };
