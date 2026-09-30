/**
 * Where uploaded bytes live, and what is allowed to be uploaded at all.
 *
 * Files go to the local filesystem under UPLOADS_DIR, which is a Docker volume in
 * the compose stack. Keeping this behind one module means swapping in S3 or
 * Firebase Storage later touches this file and nothing else.
 */
const fs = require('fs/promises');
const path = require('path');
const crypto = require('crypto');

const UPLOADS_ROOT = process.env.UPLOADS_DIR
  ? path.resolve(process.env.UPLOADS_DIR)
  : path.join(__dirname, '../../../uploads');

// SRS FR6.1 caps disease photos at 10MB; the same ceiling is applied to every
// upload so one limit governs.
const MAX_BYTES = 10 * 1024 * 1024;

/**
 * Allowed types, each with the signature its bytes must actually start with.
 *
 * The Content-Type header and the filename extension are both supplied by the
 * client and neither is evidence of anything. A .jpg header on a payload whose
 * bytes say otherwise is the whole point of checking here.
 */
const ALLOWED = {
  'image/jpeg':      { ext: 'jpg', magic: [Buffer.from([0xff, 0xd8, 0xff])] },
  'image/png':       { ext: 'png', magic: [Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])] },
  'application/pdf': { ext: 'pdf', magic: [Buffer.from('%PDF-')] },
};

function uploadError(message, field = 'file') {
  const err = new Error(message);
  err.statusCode = 422;
  err.errors = [{ field, message }];
  return err;
}

/**
 * Decide the real type from the bytes, and confirm the client's claim matches it.
 * Returns the canonical mime type.
 */
function detectMimeType(buffer, claimedMime) {
  const detected = Object.entries(ALLOWED).find(([, spec]) =>
    spec.magic.some((sig) => buffer.length >= sig.length && buffer.subarray(0, sig.length).equals(sig)));

  if (!detected) {
    throw uploadError('That file type is not supported. Upload a JPEG, PNG or PDF.');
  }
  const [mime] = detected;

  // A mismatch means the client is wrong about its own file, or lying about it.
  // Either way the safe move is to refuse rather than quietly re-label it.
  if (claimedMime && claimedMime !== mime) {
    throw uploadError(`The file is a ${mime}, but it was sent as ${claimedMime}.`);
  }
  return mime;
}

/**
 * Write the bytes and return the path to store, relative to the uploads root.
 *
 * The name is a random id plus an extension derived from the *detected* type.
 * Nothing the client sent contributes to the path, so a filename like
 * `../../etc/passwd` has nowhere to go.
 */
async function save(buffer, { kind, mimeType }) {
  const now = new Date();
  const relativeDir = path.join(
    kind,
    String(now.getUTCFullYear()),
    String(now.getUTCMonth() + 1).padStart(2, '0'),
  );
  const filename = `${crypto.randomUUID()}.${ALLOWED[mimeType].ext}`;

  await fs.mkdir(path.join(UPLOADS_ROOT, relativeDir), { recursive: true });
  await fs.writeFile(path.join(UPLOADS_ROOT, relativeDir, filename), buffer);

  // Always forward slashes: the value is stored in the database and read back on
  // whichever platform happens to serve it.
  return path.posix.join(relativeDir.split(path.sep).join('/'), filename);
}

/**
 * Resolve a stored path back to an absolute one, refusing anything that escapes
 * the uploads root. The rows are ours, but a path-traversal check on the way out
 * costs nothing and turns a future bug into a 404 instead of a file disclosure.
 */
function resolve(storagePath) {
  const absolute = path.resolve(UPLOADS_ROOT, storagePath);
  const root = path.resolve(UPLOADS_ROOT);
  if (absolute !== root && !absolute.startsWith(root + path.sep)) {
    throw Object.assign(new Error('Attachment not found'), { statusCode: 404 });
  }
  return absolute;
}

async function remove(storagePath) {
  try {
    await fs.unlink(resolve(storagePath));
  } catch (err) {
    // Already gone is the desired end state; anything else is worth knowing about
    // but is not a reason to fail the caller's request.
    if (err.code !== 'ENOENT') console.error('[attachments] unlink failed', storagePath, err.message);
  }
}

module.exports = { UPLOADS_ROOT, MAX_BYTES, ALLOWED, detectMimeType, save, resolve, remove, uploadError };
