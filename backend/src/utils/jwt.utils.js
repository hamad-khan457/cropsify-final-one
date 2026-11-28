const jwt = require('jsonwebtoken');
const crypto = require('crypto');

const ACCESS_SECRET = process.env.JWT_ACCESS_SECRET;
const REFRESH_SECRET = process.env.JWT_REFRESH_SECRET;
const ACCESS_EXPIRES = process.env.JWT_ACCESS_EXPIRES_IN || '15m';
const REFRESH_EXPIRES = process.env.JWT_REFRESH_EXPIRES_IN || '7d';

/**
 * Generate short-lived access token.
 */
function signAccessToken(payload) {
  return jwt.sign(payload, ACCESS_SECRET, { expiresIn: ACCESS_EXPIRES });
}

/**
 * Generate long-lived refresh token.
 */
function signRefreshToken(payload) {
  return jwt.sign(payload, REFRESH_SECRET, { expiresIn: REFRESH_EXPIRES });
}

/**
 * Verify access token; throws on invalid/expired.
 */
function verifyAccessToken(token) {
  return jwt.verify(token, ACCESS_SECRET);
}

/**
 * Verify refresh token; throws on invalid/expired.
 */
function verifyRefreshToken(token) {
  return jwt.verify(token, REFRESH_SECRET);
}

/**
 * Hash a refresh token for safe storage in DB.
 */
function hashToken(token) {
  return crypto.createHash('sha256').update(token).digest('hex');
}

/**
 * Build the standard token pair returned to clients.
 */
function buildTokenPair(user, sessionId = null) {
  const payload = {
    sub: user.id,
    role: user.role,
    email: user.email,
    // The sign-in this token belongs to. The auth middleware refuses a token
    // whose session was logged out from another phone ("Security & devices").
    ...(sessionId ? { sid: sessionId } : {}),
  };
  // `jti` makes every refresh token unique. Without it, two sign-ins landing in
  // the same second sign byte-identical JWTs, whose SHA-256 collides on the
  // UNIQUE refresh_tokens.token_hash -- surfacing to the client as a bogus
  // "record already exists" 409. Double-tapping Sign in was enough to trigger it.
  return {
    accessToken: signAccessToken(payload),
    refreshToken: signRefreshToken({ sub: user.id, jti: crypto.randomUUID() }),
  };
}

/**
 * The key for links mailed out of the app (a receipt in an emailed report).
 * Derived from the access secret rather than equal to it, so a link can never be
 * presented as an access token, nor an access token as a link.
 */
const linkSecret = () => crypto.createHmac('sha256', ACCESS_SECRET).update('mailed-link').digest();

/**
 * A link that opens one attachment as `sub` would see it. It proves only who
 * asked for the link; whether they may still see the file is checked on open.
 */
function signAttachmentLink({ sub, att }, expiresIn = '30d') {
  return jwt.sign({ sub, att }, linkSecret(), { expiresIn });
}

function verifyAttachmentLink(token) {
  return jwt.verify(token, linkSecret());
}

module.exports = {
  signAccessToken,
  signRefreshToken,
  verifyAccessToken,
  verifyRefreshToken,
  signAttachmentLink,
  verifyAttachmentLink,
  hashToken,
  buildTokenPair,
};