const crypto = require('crypto');

/**
 * Encryption at rest for personal identifiers (NFR-S3).
 *
 * A CNIC is stored as AES-256-GCM ciphertext ("v1:" + base64 of iv | tag | data),
 * so a copied database or backup does not hand out national ID numbers. Beside it
 * sits `cnic_hash`, a keyed HMAC of the digits, which keeps uniqueness and exact
 * lookups (duplicate registration, admin search by CNIC) working without
 * decrypting anything.
 *
 * Both keys are derived from PII_ENCRYPTION_KEY — 32 random bytes, base64 — which
 * lives only in .env. Lose it and stored CNICs cannot be read back, so back it up
 * with the database backups.
 */

const PREFIX = 'v1:';
const IV_BYTES = 12;
const TAG_BYTES = 16;

let keys = null;

function getKeys() {
  if (keys) return keys;
  const raw = process.env.PII_ENCRYPTION_KEY;
  const master = raw ? Buffer.from(raw, 'base64') : null;
  if (!master || master.length !== 32) {
    throw new Error('PII_ENCRYPTION_KEY must be set to 32 random bytes, base64-encoded '
      + '(node -e "console.log(require(\'crypto\').randomBytes(32).toString(\'base64\'))")');
  }
  const derive = (info) => Buffer.from(crypto.hkdfSync('sha256', master, Buffer.alloc(0), info, 32));
  keys = { enc: derive('cropsify-pii-encryption'), mac: derive('cropsify-pii-lookup') };
  return keys;
}

/** Fail at start-up, not at the first registration, when the key is missing. */
function assertKey() {
  getKeys();
}

function isEncrypted(value) {
  return typeof value === 'string' && value.startsWith(PREFIX);
}

function encrypt(plain) {
  if (plain === null || plain === undefined || plain === '') return null;
  const iv = crypto.randomBytes(IV_BYTES);
  const cipher = crypto.createCipheriv('aes-256-gcm', getKeys().enc, iv);
  const data = Buffer.concat([cipher.update(String(plain), 'utf8'), cipher.final()]);
  return PREFIX + Buffer.concat([iv, cipher.getAuthTag(), data]).toString('base64');
}

/**
 * Plaintext of a stored value. A value without the prefix is a row written
 * before encryption and not yet converted by `npm run migrate`; it is returned
 * as it is rather than hidden from its owner.
 */
function decrypt(stored) {
  if (stored === null || stored === undefined) return null;
  if (!isEncrypted(stored)) return stored;
  const buf = Buffer.from(stored.slice(PREFIX.length), 'base64');
  const decipher = crypto.createDecipheriv('aes-256-gcm', getKeys().enc, buf.subarray(0, IV_BYTES));
  decipher.setAuthTag(buf.subarray(IV_BYTES, IV_BYTES + TAG_BYTES));
  return Buffer.concat([decipher.update(buf.subarray(IV_BYTES + TAG_BYTES)), decipher.final()]).toString('utf8');
}

/** Lookup hash of a CNIC: digits only, so "35202-1234567-1" and "3520212345671" agree. */
function cnicHash(cnic) {
  if (cnic === null || cnic === undefined) return null;
  const digits = String(cnic).replace(/\D/g, '');
  if (!digits) return null;
  return crypto.createHmac('sha256', getKeys().mac).update(digits).digest('hex');
}

/** Replaces `row.cnic` with its plaintext; for repository results. */
function withPlainCnic(row) {
  if (row && row.cnic !== undefined) row.cnic = decrypt(row.cnic);
  return row;
}

/**
 * Lookup hash of a payout account number (wallet mobile or IBAN), so two users
 * with the same account can be found without decrypting anything. Its own
 * prefix keeps it from ever matching a CNIC hash.
 */
function accountHash(number) {
  if (number === null || number === undefined) return null;
  const v = String(number).replace(/s/g, '').toUpperCase();
  if (!v) return null;
  return crypto.createHmac('sha256', getKeys().mac).update(`payout:${v}`).digest('hex');
}

module.exports = { assertKey, encrypt, decrypt, isEncrypted, cnicHash, accountHash, withPlainCnic };
