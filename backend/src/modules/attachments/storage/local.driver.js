/**
 * Uploads on the local filesystem under UPLOADS_DIR — a Docker volume in the
 * compose stack, `backend/uploads` when run straight from a checkout.
 *
 * A key (`profile_photo/2026/10/<uuid>.jpg`) is a path relative to that root,
 * the same string the S3 driver uses as its object key, so moving to a bucket is
 * a copy of this folder with nothing in the database rewritten.
 */
const fs = require('fs');
const fsp = require('fs/promises');
const path = require('path');

const UPLOADS_ROOT = process.env.UPLOADS_DIR
  ? path.resolve(process.env.UPLOADS_DIR)
  : path.join(__dirname, '../../../../uploads');

/**
 * Resolve a key to an absolute path, refusing anything that escapes the root.
 * The keys are ours, but a traversal check on the way out costs nothing and
 * turns a future bug into a 404 instead of a file disclosure.
 */
function resolve(key) {
  const absolute = path.resolve(UPLOADS_ROOT, key);
  const root = path.resolve(UPLOADS_ROOT);
  if (absolute !== root && !absolute.startsWith(root + path.sep)) {
    throw Object.assign(new Error('Attachment not found'), { statusCode: 404 });
  }
  return absolute;
}

async function put(key, buffer) {
  const absolute = resolve(key);
  await fsp.mkdir(path.dirname(absolute), { recursive: true });
  await fsp.writeFile(absolute, buffer);
}

/** Stat first, so a missing file fails here rather than half-way through a response. */
async function open(key) {
  const absolute = resolve(key);
  const { size } = await fsp.stat(absolute);
  return { stream: fs.createReadStream(absolute), size };
}

/** Already gone is the desired end state, so ENOENT is not an error. */
async function remove(key) {
  try {
    await fsp.unlink(resolve(key));
  } catch (err) {
    if (err.code !== 'ENOENT') throw err;
  }
}

module.exports = { name: 'local', UPLOADS_ROOT, resolve, put, open, remove };
