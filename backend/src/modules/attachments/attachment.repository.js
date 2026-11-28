const { query } = require('../../config/database');

// `client_point` is omitted: it is derived from client_lat/client_lng and would
// reach a client as unreadable WKB hex. It exists for server-side spatial checks.
const ATTACHMENT_COLUMNS = `id, uploaded_by, kind, mime_type, size_bytes, original_name,
       client_lat, client_lng, client_captured_at, hidden_at, created_at`;

async function insert({ uploadedBy, kind, mimeType, sizeBytes, storagePath, originalName,
                        clientLat, clientLng, clientCapturedAt }) {
  const { rows } = await query(
    `INSERT INTO attachments
       (uploaded_by, kind, mime_type, size_bytes, storage_path, original_name,
        client_lat, client_lng, client_point, client_captured_at)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,
             CASE WHEN $7::numeric IS NULL OR $8::numeric IS NULL THEN NULL
                  ELSE ST_SetSRID(ST_MakePoint($8::float8, $7::float8), 4326) END,
             $9)
     RETURNING ${ATTACHMENT_COLUMNS}`,
    [uploadedBy, kind, mimeType, sizeBytes, storagePath, originalName ?? null,
     clientLat ?? null, clientLng ?? null, clientCapturedAt ?? null],
  );
  return rows[0];
}

/** Includes storage_path, which the service needs to stream the file. */
async function findById(id) {
  const { rows } = await query(
    `SELECT ${ATTACHMENT_COLUMNS}, storage_path FROM attachments WHERE id = $1`,
    [id],
  );
  return rows[0] || null;
}

async function deleteById(id, uploadedBy) {
  const { rows } = await query(
    'DELETE FROM attachments WHERE id = $1 AND uploaded_by = $2 RETURNING id, storage_path',
    [id, uploadedBy],
  );
  return rows[0] || null;
}

module.exports = { insert, findById, deleteById, ATTACHMENT_COLUMNS };
