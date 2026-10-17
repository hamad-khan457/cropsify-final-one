const parcelRepo = require('../parcels/parcel.repository');
const repo = require('./recommendation.repository');
const { agroRequest, recommendToken } = require('../../utils/agro.client');

// parcel.validators.js soil codes -> the USDA texture names the agro service scores.
const SOIL_TEXTURE = {
  clay: 'clay',
  sandy: 'sand',
  loamy: 'loam',
  'clay-loam': 'clay loam',
  'sandy-loam': 'sandy loam',
  silt: 'silt',
  'silty-clay': 'silty clay',
};

// parcel.validators.js irrigation codes -> the agro service's water sources. Without a
// measured water figure the service estimates the parcel's water from the source.
const IRRIGATION_SOURCE = {
  canal: 'canal',
  tubewell: 'tubewell',
  drip: 'drip',
  sprinkler: 'sprinkler',
  rainwater: 'rainfed',
  other: 'other',
};

// With no season asked for, recommend what can be sown soon rather than guess a season.
const DEFAULT_SOWING_WINDOW_DAYS = 60;
const MAX_PREVIOUS_CROPS = 3;

// The bounding box the agro service accepts for a parcel (Pakistan).
const LAT_RANGE = [23.0, 37.5];
const LON_RANGE = [60.0, 78.0];

function notFound(message) {
  return Object.assign(new Error(message), { statusCode: 404 });
}

function unprocessable(message) {
  return Object.assign(new Error(message), { statusCode: 422 });
}

/** The boundary vertices inside Pakistan, or null when fewer than 3 remain. */
function boundaryPoints(coordinates) {
  const points = (Array.isArray(coordinates) ? coordinates : [])
    .filter((p) => Number.isFinite(p?.lat) && Number.isFinite(p?.lng))
    .filter((p) => p.lat >= LAT_RANGE[0] && p.lat <= LAT_RANGE[1]
      && p.lng >= LON_RANGE[0] && p.lng <= LON_RANGE[1])
    .map((p) => ({ lat: p.lat, lon: p.lng }));
  return points.length >= 3 ? points : null;
}

/**
 * What grew on the parcel, most recent first: the crop in the ground now, then the
 * recorded seasons newest first (the repository orders crop_history that way).
 */
function previousCrops(parcel) {
  const history = (parcel.crop_history || []).map((h) => h.crop_name);
  const current = (parcel.active_crop || '').trim();
  // The current crop is often recorded in the history too; count it once.
  if (current && (history[0] || '').trim().toLowerCase() === current.toLowerCase()) history.shift();
  return [current, ...history]
    .map((name) => (name || '').trim())
    .filter(Boolean)
    .slice(0, MAX_PREVIOUS_CROPS);
}

/** "Chak 45, Okara, Punjab" -> ["Chak 45", "Okara", "Punjab"]: each part may be the district. */
function districtCandidates(location) {
  return (location || '').split(',').map((s) => s.trim()).filter(Boolean).slice(0, 3);
}

function pipelineRequest(parcel, options) {
  const request = { limit: options.limit || 3 };
  if (options.season) request.season = options.season;
  if (options.sowingWithinDays || !options.season) {
    request.sowing_within_days = options.sowingWithinDays || DEFAULT_SOWING_WINDOW_DAYS;
  }
  if (options.sowingMonth) request.sowing_month = options.sowingMonth;
  if (options.availableWaterMm !== undefined) request.available_water_mm = options.availableWaterMm;

  const ec = options.soilEcDsM ?? parcel.soil_ec_ds_m;
  if (ec !== undefined && ec !== null) request.soil_ec_ds_m = Number(ec);
  if (IRRIGATION_SOURCE[parcel.irrigation]) request.irrigation = IRRIGATION_SOURCE[parcel.irrigation];
  if (SOIL_TEXTURE[parcel.soil_type]) request.soil_texture = SOIL_TEXTURE[parcel.soil_type];
  if (parcel.ph_level !== null && parcel.ph_level !== undefined) request.soil_ph = Number(parcel.ph_level);
  if (Number(parcel.area_acres) > 0) request.area_acres = Number(parcel.area_acres);

  const boundary = boundaryPoints(parcel.coordinates);
  if (boundary) request.boundary = boundary;
  const previous = previousCrops(parcel);
  if (previous.length) request.previous_crops = previous;
  return request;
}

function present(row) {
  return {
    id: row.id,
    parcelId: row.parcel_id,
    createdAt: row.created_at,
    yieldModelId: row.yield_model_id,
    acceptedCropId: row.accepted_crop_id,
    acceptedAt: row.accepted_at,
    request: row.request,
    ...row.result,
  };
}

/**
 * Run the crop recommendation pipeline for one of the landowner's parcels and
 * keep the full result. The stored copy is what the landowner saw: later edits
 * to the knowledge base, the training data, the model or prices never rewrite it.
 */
async function recommendForParcel(userId, options) {
  const parcel = await parcelRepo.findByIdAndOwner(options.parcelId, userId);
  if (!parcel || !parcel.is_active) throw notFound('Parcel not found');

  const request = pipelineRequest(parcel, options);
  const districts = districtCandidates(parcel.location);
  const hasBoundary = request.boundary !== undefined;
  if (!districts.length && !hasBoundary) {
    throw unprocessable(
      'Add the parcel\'s district to its location (e.g. "Okara") or draw its boundary before asking for a crop plan.',
    );
  }

  // Try each part of the location as the district name ("Pir Sohawa, Islamabad"
  // is placed by "Islamabad"). With a boundary the service does not reject an
  // unknown name - it places the parcel by its coordinates - so that placement
  // is kept only when no part of the location names a district.
  const attempts = districts.length ? districts : [undefined];
  let sent;
  let result;
  let byCoordinates;
  for (const [i, district] of attempts.entries()) {
    const last = i === attempts.length - 1;
    sent = district ? { ...request, district } : request;
    try {
      ({ data: result } = await agroRequest('POST', '/recommend', { token: recommendToken(), body: sent }));
    } catch (err) {
      const unknownDistrict = err.statusCode === 404 && /unknown district/i.test(err.message);
      if (unknownDistrict && !last) continue;
      if (err.statusCode === 404) {
        throw unprocessable(
          `Could not place this parcel in an agro-ecological zone (${err.message}). `
          + 'Set its location to the district name, e.g. "Okara", or draw its boundary.',
        );
      }
      throw err;
    }
    if (!district || result.resolution?.method === 'district name') break;
    byCoordinates = byCoordinates || { sent, result };
    if (last) ({ sent, result } = byCoordinates);
  }

  const saved = await repo.create({
    userId,
    parcelId: parcel.id,
    request: sent,
    result,
    yieldModelId: result.pipeline?.yield_model?.id ?? null,
  });
  return present(saved);
}

function listForUser(userId, parcelId) {
  return repo.findAllByUser(userId, parcelId);
}

async function getForUser(id, userId) {
  const row = await repo.findByIdAndUser(id, userId);
  if (!row) throw notFound('Recommendation not found');
  return present(row);
}

async function acceptCrop(id, userId, cropId) {
  const row = await repo.findByIdAndUser(id, userId);
  if (!row) throw notFound('Recommendation not found');
  const choice = (row.result.recommendations || []).find((r) => r.crop_id === cropId);
  if (!choice) throw unprocessable('cropId must be one of the crops in this recommendation');

  const updated = await repo.accept({
    id, userId, parcelId: row.parcel_id, cropId, cropName: choice.crop_name,
  });

  // FR2.12 / ER12: accepting lays out the season. Required lazily to keep the
  // recommendation module loadable on its own, and best effort by design — the
  // acceptance is already saved, and a plan that failed to generate can be
  // regenerated, while a lost acceptance cannot.
  const parcel = await parcelRepo.findByIdAndOwner(row.parcel_id, userId);
  const planResult = parcel
    ? await require('../plans/plan.service').createFromRecommendation({
        recommendation: row, cropId, userId, parcel,
      })
    : null;

  return {
    ...present(updated),
    plan: planResult?.plan || null,
    planActivities: planResult?.activities || [],
    planConflict: planResult?.conflict || null,
    // 'active' or 'awaiting_manager'. A waiting plan starts by itself when a
    // manager joins the parcel; the app says so rather than opening an empty season.
    planStatus: planResult?.plan?.status || null,
    needsManager: Boolean(planResult?.needsManager),
    tasksCreated: planResult?.tasksCreated || 0,
  };
}

module.exports = { recommendForParcel, listForUser, getForUser, acceptCrop };
