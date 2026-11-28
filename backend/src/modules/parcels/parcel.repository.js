const { query, transaction } = require('../../config/database');
const { buildBoundary } = require('./parcel.geometry');

// `boundary` is deliberately absent: it is the server's copy of the shape, and it
// would reach the client as an unreadable WKB hex string. The app reads the same
// polygon from `coordinates`.
const PARCEL_COLUMNS = `id, owner_id, name, location, area_acres, soil_type, ph_level,
       soil_ec_ds_m, nitrogen, phosphorus, potassium, irrigation, coordinates,
       active_crop, ndvi_score, is_active, created_at, updated_at`;

// PATCH body key -> column. `area_acres` is not here and must never be: the area
// is derived from the boundary, so a client cannot set it directly.
const UPDATABLE = {
  name:       'name',
  location:   'location',
  soilType:   'soil_type',
  soil_type:  'soil_type',
  phLevel:    'ph_level',
  ph_level:   'ph_level',
  soilEcDsM:  'soil_ec_ds_m',
  soil_ec_ds_m: 'soil_ec_ds_m',
  nitrogen:   'nitrogen',
  phosphorus: 'phosphorus',
  potassium:  'potassium',
  irrigation: 'irrigation',
  activeCrop: 'active_crop',
  active_crop: 'active_crop',
};

async function findAllByOwner(ownerId) {
  const { rows } = await query(
    `SELECT id, name, location, area_acres, soil_type, ph_level, soil_ec_ds_m,
            nitrogen, phosphorus, potassium, irrigation,
            coordinates, active_crop, ndvi_score, is_active, created_at
     FROM parcels WHERE owner_id = $1 AND is_active = TRUE
     ORDER BY created_at DESC`,
    [ownerId],
  );
  return rows;
}

async function findByIdAndOwner(id, ownerId) {
  const { rows } = await query(
    `SELECT p.id, p.owner_id, p.name, p.location, p.area_acres, p.soil_type, p.ph_level,
            p.soil_ec_ds_m, p.nitrogen, p.phosphorus, p.potassium, p.irrigation,
            p.coordinates, p.active_crop, p.ndvi_score, p.is_active,
            p.created_at, p.updated_at,
            COALESCE(
              json_agg(ch ORDER BY ch.year DESC, ch.created_at DESC)
              FILTER (WHERE ch.id IS NOT NULL), '[]'
            ) AS crop_history
     FROM parcels p
     LEFT JOIN crop_history ch ON ch.parcel_id = p.id
     WHERE p.id = $1 AND p.owner_id = $2
     GROUP BY p.id`,
    [id, ownerId],
  );
  return rows[0] || null;
}

/**
 * Insert a parcel. When coordinates are given they are validated and measured by
 * PostGIS inside the same transaction as the insert, so the stored area always
 * belongs to the stored boundary. Any `areaAcres` the caller sent is ignored.
 */
async function create({ ownerId, name, location, soilType, phLevel, soilEcDsM,
                        nitrogen, phosphorus, potassium, irrigation, coordinates }) {
  const ring = Array.isArray(coordinates) ? coordinates : [];

  return transaction(async (client) => {
    let geojson = null;
    let areaAcres = null;
    if (ring.length > 0) {
      ({ geojson, areaAcres } = await buildBoundary(client, ring));
    }

    const { rows } = await client.query(
      `INSERT INTO parcels
         (owner_id, name, location, area_acres, soil_type, ph_level, soil_ec_ds_m,
          nitrogen, phosphorus, potassium, irrigation, coordinates, boundary)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,
               CASE WHEN $13::text IS NULL THEN NULL
                    ELSE ST_SetSRID(ST_GeomFromGeoJSON($13), 4326) END)
       RETURNING ${PARCEL_COLUMNS}`,
      [ownerId, name, location, areaAcres, soilType, phLevel, soilEcDsM ?? null,
       nitrogen, phosphorus, potassium, irrigation,
       JSON.stringify(ring), geojson],
    );
    return rows[0];
  });
}

/**
 * Patch a parcel. If `coordinates` is present it is re-validated and both the
 * boundary and the area are recomputed; if it is absent, coordinates, boundary
 * and area are all left alone.
 */
async function update(id, ownerId, fields) {
  const sets = [];
  const vals = [];
  let i = 1;

  for (const [key, value] of Object.entries(fields)) {
    const column = UPDATABLE[key];
    if (!column) continue;
    if (sets.some((s) => s.startsWith(`${column} =`))) continue; // camel + snake of the same field
    sets.push(`${column} = $${i++}`);
    vals.push(value);
  }

  const redrawing = Object.prototype.hasOwnProperty.call(fields, 'coordinates');
  if (!sets.length && !redrawing) {
    throw Object.assign(new Error('No valid fields to update'), { statusCode: 400 });
  }

  return transaction(async (client) => {
    if (redrawing) {
      const ring = Array.isArray(fields.coordinates) ? fields.coordinates : [];
      if (ring.length > 0) {
        const { geojson, areaAcres } = await buildBoundary(client, ring);
        sets.push(`coordinates = $${i++}`); vals.push(JSON.stringify(ring));
        sets.push(`boundary = ST_SetSRID(ST_GeomFromGeoJSON($${i++}), 4326)`); vals.push(geojson);
        sets.push(`area_acres = $${i++}`); vals.push(areaAcres);
      } else {
        // An explicit empty boundary clears the shape, and the area with it.
        sets.push(`coordinates = '[]'::jsonb`);
        sets.push(`boundary = NULL`);
        sets.push(`area_acres = NULL`);
      }
    }

    sets.push('updated_at = NOW()');
    vals.push(id, ownerId);

    const { rows } = await client.query(
      `UPDATE parcels SET ${sets.join(', ')}
       WHERE id = $${i++} AND owner_id = $${i}
       RETURNING ${PARCEL_COLUMNS}`,
      vals,
    );
    return rows[0] || null;
  });
}

async function softDelete(id, ownerId) {
  const { rows } = await query(
    `UPDATE parcels SET is_active = FALSE, updated_at = NOW()
     WHERE id = $1 AND owner_id = $2 RETURNING id`,
    [id, ownerId],
  );
  return rows[0] || null;
}

async function addCropHistory({ parcelId, cropName, season, year, yieldMds, notes }) {
  const { rows } = await query(
    `INSERT INTO crop_history (parcel_id, crop_name, season, year, yield_mds, notes)
     VALUES ($1,$2,$3,$4,$5,$6) RETURNING *`,
    [parcelId, cropName, season, year, yieldMds, notes],
  );
  return rows[0];
}

/** Who owns a parcel — for system jobs acting on the landowner's behalf. */
async function findOwnerOf(id) {
  const { rows } = await query(
    'SELECT id, owner_id, name, is_active FROM parcels WHERE id = $1',
    [id],
  );
  return rows[0] || null;
}

module.exports = {
  findAllByOwner,
  findByIdAndOwner,
  findOwnerOf,
  create,
  update,
  softDelete,
  addCropHistory,
};
