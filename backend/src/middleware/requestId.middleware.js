/**
 * Gives every request its X-Request-ID (utils/requestContext).
 *
 *   assignRequestId   first in the chain: decides the id, sets req.id and the response header
 *   bindRequestId     after the body parsers: runs the rest of the request inside the id's
 *                     context. Not earlier: a body parser resumes the request in the
 *                     context the stream was created in, which would drop it.
 */
const { HEADER, acceptOrMake, runWithRequestId } = require('../utils/requestContext');

function assignRequestId(req, res, next) {
  req.id = acceptOrMake(req.get(HEADER));
  res.set(HEADER, req.id);
  next();
}

function bindRequestId(req, res, next) {
  runWithRequestId(req.id || acceptOrMake(), next);
}

module.exports = { assignRequestId, bindRequestId };
