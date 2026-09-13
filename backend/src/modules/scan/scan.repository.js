const { query } = require('../../config/database');

async function create({ userId, parcelId, crop, disease, rawLabel, confidence, status, top5 }) {
  const { rows } = await query(
    `INSERT INTO scans (user_id, parcel_id, crop, disease, raw_label, confidence, status, top5)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8)
     RETURNING *`,
    [userId, parcelId || null, crop || null, disease, rawLabel, confidence, status, JSON.stringify(top5 || [])],
  );
  return rows[0];
}

// pg returns DECIMAL columns as strings — coerce back to a number for JSON consumers.
function _mapRow(row) {
  return row && { ...row, confidence: parseFloat(row.confidence) };
}

async function findAllByUser(userId) {
  const { rows } = await query(
    `SELECT id, parcel_id, crop, disease, raw_label, confidence, status, top5, created_at
     FROM scans WHERE user_id = $1
     ORDER BY created_at DESC`,
    [userId],
  );
  return rows.map(_mapRow);
}

async function findByIdAndUser(id, userId) {
  const { rows } = await query(
    `SELECT id, parcel_id, crop, disease, raw_label, confidence, status, top5, created_at
     FROM scans WHERE id = $1 AND user_id = $2`,
    [id, userId],
  );
  return _mapRow(rows[0]) || null;
}

module.exports = { create, findAllByUser, findByIdAndUser };
