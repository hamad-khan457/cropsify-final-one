/**
 * Where uploaded bytes live, and what is allowed to be uploaded at all.
 *
 * The bytes go to a driver picked by STORAGE_DRIVER: `local` (the default, a
 * folder under UPLOADS_DIR) or `s3` (a bucket — see storage/s3.driver.js).
 * Everything else here — which types are allowed, how a file is named — is the
 * same for both, so the key stored in `attachments.storage_path` means the same
 * thing on disk and in a bucket, and switching driver is copying the files.
 */
const path = require('path');
const crypto = require('crypto');

const DRIVERS = {
  local: () => require('./storage/local.driver'),
  s3: () => require('./storage/s3.driver'),
};
const driverName = (process.env.STORAGE_DRIVER || 'local').toLowerCase();
if (!DRIVERS[driverName]) {
  throw new Error(`Unknown STORAGE_DRIVER "${driverName}" (use local or s3)`);
}
const driver = DRIVERS[driverName]();
const local = require('./storage/local.driver');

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
  // Voice messages: AAC in an MP4 container (.m4a), what the app records on both
  // Android and iOS. The signature is the `ftyp` box, four bytes in. Phones label
  // the same file several ways, hence the aliases.
  'audio/mp4':       { ext: 'm4a', magic: [Buffer.from('ftyp')], offset: 4,
                       aliases: ['audio/m4a', 'audio/x-m4a', 'audio/aac', 'video/mp4'] },
};

/** The types each attachment kind may be — a receipt is never audio, a voice message never a PDF. */
const KIND_TYPES = {
  voice_message: ['audio/mp4'],
  // A screenshot or a photo of the problem, sent with a support request.
  support_photo: ['image/jpeg', 'image/png'],
  profile_photo: ['image/jpeg', 'image/png'],
  // A before/after photo on a treatment follow-up, uploaded only when the user chooses to.
  treatment_photo: ['image/jpeg', 'image/png'],
};
const DEFAULT_TYPES = ['image/jpeg', 'image/png', 'application/pdf'];
const typesFor = (kind) => KIND_TYPES[kind] || DEFAULT_TYPES;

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
function detectMimeType(buffer, claimedMime, kind) {
  const detected = Object.entries(ALLOWED).find(([, spec]) => {
    const at = spec.offset || 0;
    return spec.magic.some((sig) => buffer.length >= at + sig.length
      && buffer.subarray(at, at + sig.length).equals(sig));
  });

  const allowed = typesFor(kind);
  if (!detected || !allowed.includes(detected[0])) {
    throw uploadError(kind === 'voice_message'
      ? 'A voice message must be an .m4a recording.'
      : 'That file type is not supported. Upload a JPEG, PNG or PDF.');
  }
  const [mime, spec] = detected;

  // A mismatch means the client is wrong about its own file, or lying about it.
  // Either way the safe move is to refuse rather than quietly re-label it.
  if (claimedMime && claimedMime !== mime && !(spec.aliases || []).includes(claimedMime)) {
    throw uploadError(`The file is a ${mime}, but it was sent as ${claimedMime}.`);
  }
  return mime;
}

/**
 * Store the bytes and return the key to keep in the row.
 *
 * The key is `<kind>/<year>/<month>/<random id>.<ext>`, the extension from the
 * *detected* type. Nothing the client sent contributes to it, so a filename like
 * `../../etc/passwd` has nowhere to go. Forward slashes always: it is an S3 key
 * as well as a relative path.
 */
async function save(buffer, { kind, mimeType }) {
  const now = new Date();
  const key = path.posix.join(
    kind,
    String(now.getUTCFullYear()),
    String(now.getUTCMonth() + 1).padStart(2, '0'),
    `${crypto.randomUUID()}.${ALLOWED[mimeType].ext}`,
  );
  await driver.put(key, buffer, { mimeType });
  return key;
}

/** `{ stream, size }` for a stored key. A missing file rejects with code ENOENT. */
function open(storagePath) {
  return driver.open(storagePath);
}

async function remove(storagePath) {
  try {
    await driver.remove(storagePath);
  } catch (err) {
    // Anything here is worth knowing about but is not a reason to fail the
    // caller's request: the row is already gone.
    console.error('[attachments] delete failed', storagePath, err.message);
  }
}

module.exports = {
  MAX_BYTES, ALLOWED, detectMimeType, save, open, remove, uploadError,
  driver: driver.name,
  // Local-driver details, for tests that look at the folder directly.
  UPLOADS_ROOT: local.UPLOADS_ROOT,
  resolve: local.resolve,
};
