const { verifyAccessToken } = require('../utils/jwt.utils');
const { error } = require('../utils/response.utils');

/**
 * Protect routes — validates Bearer JWT access token.
 * Attaches decoded payload to req.user.
 *
 * A token names the sign-in it belongs to (`sid`). If that phone was logged out
 * from "Security & devices", its token is refused at once with
 * code SESSION_ENDED — instead of working on until it expires. Tokens issued
 * before sessions existed carry no `sid` and are accepted until they expire.
 */
function authenticate(req, res, next) {
  const authHeader = req.headers.authorization;

  if (!authHeader || !authHeader.startsWith('Bearer ')) {
    return error(res, 'Authentication token required', 401);
  }

  const token = authHeader.split(' ')[1];

  let decoded;
  try {
    decoded = verifyAccessToken(token);
  } catch (err) {
    if (err.name === 'TokenExpiredError') {
      return error(res, 'Token expired', 401);
    }
    return error(res, 'Invalid token', 401);
  }

  req.user = decoded;
  if (!decoded.sid) return next();

  // Required here, not at the top: the auth service pulls in modules that load
  // this middleware through their routes.
  return require('../modules/auth/auth.service').isSessionLive(decoded.sid)
    .then((live) => {
      if (live) return next();
      return res.status(401).json({
        success: false,
        message: 'You were logged out of this device. Please sign in again.',
        code: 'SESSION_ENDED',
      });
    })
    .catch(next);
}

module.exports = { authenticate };
