/**
 * HTTP client for cropsify-agro-service — the crop recommendation microservice.
 *
 * The service runs on the private network and trusts only this gateway: every call
 * carries a shared X-Service-Token. There are two, so the credential used for
 * landowner recommendations can never write the knowledge base or training data:
 *
 *   AGRO_RECOMMEND_TOKEN   POST /recommend
 *   AGRO_ADMIN_TOKEN       /admin/*
 */
const { createBreaker } = require('./circuitBreaker');
const { withRequestId } = require('./requestContext');

const BASE_URL = (process.env.AGRO_SERVICE_URL || 'http://localhost:8000').replace(/\/+$/, '');
const TIMEOUT_MS = parseInt(process.env.AGRO_SERVICE_TIMEOUT_MS || '20000', 10);

// `expose` lets the error middleware show the message even on a 5xx.
function serviceError(message, statusCode, expose = false) {
  return Object.assign(new Error(message), { statusCode, expose });
}

// FastAPI puts the reason in `detail`: a string, or a list of validation errors.
function describe(payload) {
  const detail = payload && payload.detail;
  if (typeof detail === 'string') return detail;
  if (Array.isArray(detail)) {
    return detail
      .map((d) => {
        const where = (d.loc || []).filter((p) => p !== 'body').join('.');
        return where ? `${where}: ${d.msg}` : d.msg;
      })
      .join('; ');
  }
  return null;
}

// After 5 consecutive failures, calls fail at once for 30 s (utils/circuitBreaker).
const breaker = createBreaker('crop recommendation service', {
  unavailableMessage: 'The crop recommendation service is unavailable. Please try again shortly.' });

/**
 * Call the service. Resolves `{ status, data }` on 2xx; rejects with an Error
 * carrying `statusCode` otherwise — 4xx pass the service's reason through, a
 * rejected token or a 5xx becomes 502, an unreachable service (or an open
 * circuit breaker) 503. Every call carries the request's X-Request-ID.
 */
function agroRequest(method, path, options = {}) {
  return breaker.run(() => callAgro(method, path, options));
}

async function callAgro(method, path, { token, body, query, timeoutMs = TIMEOUT_MS } = {}) {
  const url = new URL(`${BASE_URL}/api/v1${path}`);
  for (const [key, value] of Object.entries(query || {})) {
    if (typeof value === 'string' && value !== '') url.searchParams.set(key, value);
  }

  let res;
  try {
    res = await fetch(url, {
      method,
      headers: withRequestId({ 'Content-Type': 'application/json', 'X-Service-Token': token || '' }),
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch (err) {
    console.error('[agro-service]', method, url.pathname, err.message);
    throw serviceError('The crop recommendation service is unavailable. Please try again shortly.', 503, true);
  }

  const text = await res.text();
  let data = null;
  try {
    data = text ? JSON.parse(text) : null;
  } catch {
    data = null;
  }

  if (res.ok) return { status: res.status, data };
  if (res.status === 401) {
    console.error('[agro-service] service token rejected for', method, url.pathname);
    throw serviceError('The crop recommendation service is misconfigured.', 502, true);
  }
  if (res.status >= 500) {
    console.error('[agro-service]', res.status, method, url.pathname, text.slice(0, 500));
    throw serviceError('The crop recommendation service failed. Please try again.', 502, true);
  }
  throw serviceError(describe(data) || `Request rejected by the recommendation service (${res.status})`, res.status);
}

const recommendToken = () => process.env.AGRO_RECOMMEND_TOKEN;
const adminToken = () => process.env.AGRO_ADMIN_TOKEN;

module.exports = { agroRequest, recommendToken, adminToken, breaker };
