/**
 * X-Request-ID: one id per incoming request, carried to every microservice call.
 *
 * The id is taken from the caller when it sent a well-formed one (a proxy, a test),
 * otherwise made here. It is returned on the response, printed on the access log and
 * on error logs, and the service clients (agro, satellite, assistant) send it on, so
 * one request can be followed through the backend's and every service's logs.
 *
 * AsyncLocalStorage keeps it for everything the request awaits, so no function has to
 * pass it along. Background jobs run outside any request and send no id; a job may
 * name its own run with runWithRequestId.
 */
const { AsyncLocalStorage } = require('async_hooks');
const { randomUUID } = require('crypto');

const HEADER = 'X-Request-ID';
const VALID = /^[A-Za-z0-9._-]{8,64}$/;
const storage = new AsyncLocalStorage();

/** The current request's id, or undefined outside a request. */
const requestId = () => storage.getStore()?.id;

/** A supplied id if it is safe to log and forward, else a new one. */
const acceptOrMake = (supplied) => (typeof supplied === 'string' && VALID.test(supplied) ? supplied : randomUUID());

/** Run `fn` with `id` as the request id (jobs, tests). */
const runWithRequestId = (id, fn) => storage.run({ id }, fn);

/** `headers` plus X-Request-ID when there is one. */
function withRequestId(headers = {}) {
  const id = requestId();
  return id ? { ...headers, [HEADER]: id } : headers;
}

module.exports = { HEADER, requestId, acceptOrMake, runWithRequestId, withRequestId };
