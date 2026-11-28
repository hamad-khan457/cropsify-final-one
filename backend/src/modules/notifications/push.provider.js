/**
 * The only file that talks to Firebase Cloud Messaging.
 *
 * Firebase is the push *transport* and nothing else — sign-in stays our own
 * JWT/bcrypt (see docs/ARCHITECTURE.md, deliberate divergences). Swapping FCM
 * for another transport, or stubbing it in tests, touches this file alone.
 *
 * Credentials: the Firebase service-account key, from
 *   FIREBASE_SERVICE_ACCOUNT       the key's JSON, raw or base64 (in .env), or
 *   FIREBASE_SERVICE_ACCOUNT_FILE  a path to the key file.
 * Neither set → push is simply off: notify() still writes the in-app row, and the
 * app's feed still shows it. Setup: docs/PUSH-SETUP.md.
 */
const fs = require('fs');

/**
 * FCM error codes that mean the token will never work again. Not
 * `invalid-argument`: that can just as well be a bad message, and deleting a
 * working phone over our own mistake would silence it for good.
 */
const DEAD_TOKEN_CODES = new Set([
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
]);

let messaging; // lazily created firebase-admin Messaging, or null when not configured
let initialised = false;

function readCredentials() {
  const raw = process.env.FIREBASE_SERVICE_ACCOUNT;
  if (raw && raw.trim()) {
    const text = raw.trim().startsWith('{')
      ? raw.trim()
      : Buffer.from(raw.trim(), 'base64').toString('utf8');
    return JSON.parse(text);
  }
  const file = process.env.FIREBASE_SERVICE_ACCOUNT_FILE;
  if (file && fs.existsSync(file)) return JSON.parse(fs.readFileSync(file, 'utf8'));
  return null;
}

function client() {
  if (initialised) return messaging;
  initialised = true;
  try {
    const credentials = readCredentials();
    if (!credentials) {
      messaging = null;
      return null;
    }
    // Required here, not at the top: an install without push never loads it.
    const admin = require('firebase-admin');
    const app = admin.apps.find((a) => a.name === 'cropsify-push')
      || admin.initializeApp({ credential: admin.credential.cert(credentials) }, 'cropsify-push');
    messaging = app.messaging();
    console.log(`[push] Firebase Cloud Messaging ready (project ${credentials.project_id})`);
  } catch (err) {
    // A malformed key must not take the API down with it.
    console.error('[push] Firebase credentials could not be loaded — push is off:', err.message);
    messaging = null;
  }
  return messaging;
}

function isConfigured() {
  return Boolean(client());
}

/**
 * Send one message to several phones.
 * @returns {Promise<{sent: number, deadTokens: string[]}>}
 */
async function send(tokens, message) {
  const m = client();
  if (!m || !tokens.length) return { sent: 0, deadTokens: [] };

  const res = await m.sendEachForMulticast({ ...message, tokens });
  const deadTokens = [];
  res.responses.forEach((r, i) => {
    if (!r.success && isDeadToken(r.error)) deadTokens.push(tokens[i]);
  });
  return { sent: res.successCount, deadTokens };
}

/**
 * True when FCM's error is about the token itself. `invalid-argument` alone is
 * ambiguous (it may be our message), but FCM says exactly which when it is the
 * token: "The registration token is not a valid FCM registration token".
 */
function isDeadToken(error) {
  if (!error) return false;
  if (DEAD_TOKEN_CODES.has(error.code)) return true;
  return error.code === 'messaging/invalid-argument'
    && /registration token/i.test(error.message || '');
}

/**
 * For the admin panel's integration check: load the key and ask Google for an
 * access token, which proves the key is real without sending anyone a push.
 */
async function healthCheck() {
  const m = client();
  if (!m) throw Object.assign(new Error('credentials could not be loaded'), { code: 'BAD_CREDENTIALS' });
  await m.app.options.credential.getAccessToken();
  return `Signed in to project ${m.app.options.credential.projectId || 'Firebase'}`;
}

/** Tests only: forget the cached client so a changed environment is re-read. */
function reset() {
  initialised = false;
  messaging = undefined;
}

module.exports = { isConfigured, send, healthCheck, reset, isDeadToken, DEAD_TOKEN_CODES };
