const { localize } = require('./i18n.utils');

/**
 * Send a standardised success response.
 */
function success(res, data = {}, message = 'Success', statusCode = 200) {
  return res.status(statusCode).json({ success: true, message: localize(res.req, message), data });
}

/**
 * Send a standardised error response.
 */
function error(res, message = 'An error occurred', statusCode = 500, errors = null, details = null) {
  const body = { success: false, message: localize(res.req, message) };
  if (errors) body.errors = errors.map((e) => ({ ...e, message: localize(res.req, e.message) }));
  // Machine-readable context (code, attemptsRemaining, lockedUntil ...) so
  // clients can drive UI state without parsing the human-facing message.
  if (details) Object.assign(body, details);
  return res.status(statusCode).json(body);
}

module.exports = { success, error };
