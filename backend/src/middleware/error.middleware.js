const { error } = require('../utils/response.utils');

function notFoundHandler(req, res) {
  return error(res, `Route ${req.method} ${req.path} not found`, 404);
}

// eslint-disable-next-line no-unused-vars
function errorHandler(err, req, res, next) {
  console.error('[Error]', `[${req.id || '-'}]`, err.message, err.stack);

  // Postgres unique violation
  if (err.code === '23505') {
    return error(res, 'A record with that value already exists', 409);
  }

  // Postgres foreign key violation
  if (err.code === '23503') {
    return error(res, 'Referenced record does not exist', 400);
  }

  const statusCode = err.statusCode || 500;
  // `expose` marks a 5xx message written for users (e.g. "service unavailable").
  const message = statusCode < 500 || err.expose ? err.message : 'Internal server error';
  // Never leak internals on a 5xx -- details are only meaningful for 4xx, or for a
  // 5xx written for users (`expose`), such as the assistant's ASSISTANT_DISABLED.
  const details = statusCode < 500 || err.expose ? err.details || null : null;
  // Field-level errors thrown from a service (e.g. an invalid parcel boundary),
  // in the same shape validate.middleware produces so clients parse one format.
  const errors = statusCode < 500 ? err.errors || null : null;
  return error(res, message, statusCode, errors, details);
}

module.exports = { notFoundHandler, errorHandler };