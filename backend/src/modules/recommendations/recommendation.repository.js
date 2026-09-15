const { query, transaction } = require('../../config/database');

async function create({ userId, parcelId, request, result, yieldModelId }) {
  const { rows } = await query(
    `INSERT INTO crop_recommendations (user_id, parcel_id, request, result, yield_model_id)
     VALUES ($1,$2,$3,$4,$5)
     RETURNING *`,
    [userId, parcelId, JSON.stringify(request), JSON.stringify(result), yieldModelId],
  );
  return rows[0];
}

async function findAllByUser(userId, parcelId) {
  const { rows } = await query(
    `SELECT r.id, r.parcel_id, p.name AS parcel_name, r.created_at, r.yield_model_id,
            r.accepted_crop_id, r.accepted_at,
            r.request->>'season' AS season,
            jsonb_path_query_array(r.result, '$.recommendations[*].crop_name') AS crops
     FROM crop_recommendations r
     JOIN parcels p ON p.id = r.parcel_id
     WHERE r.user_id = $1 AND ($2::uuid IS NULL OR r.parcel_id = $2::uuid)
     ORDER BY r.created_at DESC
     LIMIT 50`,
    [userId, parcelId || null],
  );
  return rows;
}

async function findByIdAndUser(id, userId) {
  const { rows } = await query(
    `SELECT * FROM crop_recommendations WHERE id = $1 AND user_id = $2`,
    [id, userId],
  );
  return rows[0] || null;
}

/** Record the landowner's choice and make it the parcel's active crop, atomically. */
function accept({ id, userId, parcelId, cropId, cropName }) {
  return transaction(async (client) => {
    const { rows } = await client.query(
      `UPDATE crop_recommendations
       SET accepted_crop_id = $1, accepted_at = NOW()
       WHERE id = $2 AND user_id = $3
       RETURNING *`,
      [cropId, id, userId],
    );
    await client.query(
      `UPDATE parcels SET active_crop = $1, updated_at = NOW()
       WHERE id = $2 AND owner_id = $3`,
      [cropName, parcelId, userId],
    );
    return rows[0] || null;
  });
}

module.exports = { create, findAllByUser, findByIdAndUser, accept };
