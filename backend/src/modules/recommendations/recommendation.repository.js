const { query, transaction } = require('../../config/database');

/**
 * Store a recommendation. A season-end suggestion (`sourcePlanId`) is stored at
 * most once per season — a second attempt returns null rather than a duplicate.
 */
async function create({
  userId, parcelId, request, result, yieldModelId, trigger = 'landowner', sourcePlanId = null,
}) {
  const { rows } = await query(
    `INSERT INTO crop_recommendations
       (user_id, parcel_id, request, result, yield_model_id, trigger, source_plan_id)
     VALUES ($1,$2,$3,$4,$5,$6,$7)
     ON CONFLICT (source_plan_id) WHERE source_plan_id IS NOT NULL DO NOTHING
     RETURNING *`,
    [userId, parcelId, JSON.stringify(request), JSON.stringify(result), yieldModelId,
     trigger, sourcePlanId],
  );
  return rows[0] || null;
}

/**
 * Completed seasons from the last `withinDays` with no suggestion stored — the
 * ones whose suggestion failed at close time, for the rotation job to retry.
 * Not once the parcel has a new season: by then the question has been answered.
 */
async function findSeasonsWithoutSuggestion(withinDays, { parcelIds = null } = {}) {
  const { rows } = await query(
    `SELECT sp.id, sp.parcel_id, sp.crop_name, sp.season, sp.harvest_date
     FROM seasonal_plans sp
     JOIN parcels p ON p.id = sp.parcel_id AND p.is_active
     WHERE sp.status = 'completed'
       AND sp.updated_at > NOW() - ($1::int * INTERVAL '1 day')
       AND NOT EXISTS (SELECT 1 FROM crop_recommendations r WHERE r.source_plan_id = sp.id)
       AND NOT EXISTS (SELECT 1 FROM seasonal_plans n
                       WHERE n.parcel_id = sp.parcel_id
                         AND n.status IN ('active', 'awaiting_manager'))
       AND ($2::uuid[] IS NULL OR sp.parcel_id = ANY($2))
     ORDER BY sp.updated_at`,
    [withinDays, parcelIds],
  );
  return rows;
}

async function findAllByUser(userId, parcelId) {
  const { rows } = await query(
    `SELECT r.id, r.parcel_id, p.name AS parcel_name, r.created_at, r.yield_model_id,
            r.accepted_crop_id, r.accepted_at, r.trigger, r.source_plan_id,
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

module.exports = {
  create, findAllByUser, findByIdAndUser, accept, findSeasonsWithoutSuggestion,
};
