const path = require('path');
const repo = require('./attachment.repository');
const storage = require('./attachment.storage');

/**
 * The display name, reduced to a bare filename.
 *
 * Nothing builds a path from this — storage.save() names files itself — but it is
 * echoed back in a Content-Disposition header, and storing `../../etc/passwd` as
 * a "name" invites the first person who does use it to build a path. Strip the
 * directory here so the stored value is what it claims to be.
 */
function displayName(original) {
  if (!original) return null;
  return path.basename(String(original).replace(/\\/g, '/')).slice(0, 255) || null;
}

/**
 * Store an upload.
 *
 * The bytes are written first, then the row. If the insert fails the file is
 * removed again, so the uploads directory never accumulates orphans that no row
 * points at and nothing will ever clean up.
 */
async function upload(userId, file, { kind, clientLat, clientLng, clientCapturedAt }) {
  if (!file || !file.buffer || !file.buffer.length) {
    throw storage.uploadError('A file is required.');
  }

  const mimeType = storage.detectMimeType(file.buffer, file.mimetype);
  const storagePath = await storage.save(file.buffer, { kind, mimeType });

  try {
    return await repo.insert({
      uploadedBy: userId,
      kind,
      mimeType,
      sizeBytes: file.buffer.length,
      storagePath,
      originalName: displayName(file.originalname),
      clientLat,
      clientLng,
      clientCapturedAt,
    });
  } catch (err) {
    await storage.remove(storagePath);
    throw err;
  }
}

/**
 * Fetch an attachment the caller is allowed to see.
 *
 * Today that means the uploader. Later phases widen it: a landowner must be able
 * to open a receipt their manager uploaded, and a manager must see a worker's
 * proof photo. That check belongs here — one place, driven by `kind` and the row
 * the attachment is linked from.
 *
 * PHASE 2/3 HOOK: when tasks and expenses exist, extend this to also allow anyone
 * with access to the linked entity. Do not scatter the rule into those modules.
 *
 * Anything the caller may not see is 404, never 403: a 403 confirms the id exists.
 */
async function getForUser(id, userId) {
  const attachment = await repo.findById(id);
  if (!attachment || attachment.uploaded_by !== userId) {
    throw Object.assign(new Error('Attachment not found'), { statusCode: 404 });
  }
  return attachment;
}

/** The absolute path to stream, resolved safely inside the uploads root. */
async function getFileForUser(id, userId) {
  const attachment = await getForUser(id, userId);
  return { attachment, absolutePath: storage.resolve(attachment.storage_path) };
}

/** Row first, then bytes — a deleted row with a stray file beats a missing file with a live row. */
async function remove(id, userId) {
  const deleted = await repo.deleteById(id, userId);
  if (!deleted) throw Object.assign(new Error('Attachment not found'), { statusCode: 404 });
  await storage.remove(deleted.storage_path);
  return deleted.id;
}

module.exports = { upload, getForUser, getFileForUser, remove };
