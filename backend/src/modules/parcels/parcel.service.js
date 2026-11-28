const repo = require('./parcel.repository');
const billing = require('../billing/billing.service');

async function getMyParcels(ownerId) {
  return repo.findAllByOwner(ownerId);
}

async function getParcelById(id, ownerId) {
  const parcel = await repo.findByIdAndOwner(id, ownerId);
  if (!parcel) throw Object.assign(new Error('Parcel not found'), { statusCode: 404 });
  return parcel;
}

/**
 * `areaAcres` from the request body is deliberately dropped. The area is measured
 * from the boundary by PostGIS (see parcel.geometry.js), which also rejects a
 * shape the app should not have let the user draw — with a 422 on `coordinates`.
 */
async function registerParcel(ownerId, body) {
  const { name, location, soilType, phLevel, soilEcDsM,
          nitrogen, phosphorus, potassium, irrigation, coordinates } = body;

  // Counted here, by the server, before anything is written (402 PLAN_LIMIT).
  await billing.assertWithinLimit(ownerId, 'parcels');

  return repo.create({
    ownerId, name, location, soilType, phLevel, soilEcDsM,
    nitrogen, phosphorus, potassium, irrigation,
    coordinates: coordinates || [],
  });
}

/**
 * Only the fields in the repository's allow-list are applied. A new `coordinates`
 * array re-runs the same geometry validation as create and recomputes the area;
 * leaving it out leaves the shape and the area untouched.
 */
async function updateParcel(id, ownerId, body) {
  const parcel = await repo.update(id, ownerId, body);
  if (!parcel) throw Object.assign(new Error('Parcel not found'), { statusCode: 404 });
  return parcel;
}

async function deleteParcel(id, ownerId) {
  const result = await repo.softDelete(id, ownerId);
  if (!result) throw Object.assign(new Error('Parcel not found'), { statusCode: 404 });
}

async function addCropHistory(parcelId, ownerId, body) {
  // Verify ownership
  await getParcelById(parcelId, ownerId);
  return repo.addCropHistory({ parcelId, ...body });
}

module.exports = {
  getMyParcels,
  getParcelById,
  registerParcel,
  updateParcel,
  deleteParcel,
  addCropHistory,
};
