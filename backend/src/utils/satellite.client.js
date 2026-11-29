/**
 * HTTP client for cropsify-satellite-service — the satellite ML microservice
 * (ml/satellite-service).
 *
 * The service is stateless and private: it runs on the internal network, trusts
 * only this API through a shared X-Service-Token, and never touches the
 * database. Everything it needs goes in the request; whatever it returns is
 * stored here.
 *
 *   SATELLITE_SERVICE_URL     http://satellite-service:8001 in Docker,
 *                             http://127.0.0.1:8001 from the host
 *   SATELLITE_SERVICE_TOKEN   must match the service's SATELLITE_SERVICE_TOKEN
 *
 * Failures are not swallowed: the satellite job lets them reach
 * pollSatellite, which marks the parcel `retry` (tried again after 6 h). The
 * messages are written for the reader of satellite_parcel_status.last_error.
 */
const { createBreaker } = require('./circuitBreaker');
const { withRequestId } = require('./requestContext');

const TIMEOUT_MS = parseInt(process.env.SATELLITE_SERVICE_TIMEOUT_MS || '60000', 10);
// When the service fetches the imagery itself: Earth Search downloads tiles at
// ~80 s a pass over a slow link, and a parcel can have several passes.
const FETCH_TIMEOUT_MS = parseInt(process.env.SATELLITE_FETCH_TIMEOUT_MS || '900000', 10);

const baseUrl = () => (process.env.SATELLITE_SERVICE_URL || 'http://127.0.0.1:8001').replace(/\/+$/, '');
const token = () => process.env.SATELLITE_SERVICE_TOKEN || '';

/**
 * One request over node:http(s), resolving { ok, status, text } like fetch.
 *
 * Not fetch: Node's fetch (undici) gives up after 300 s without response headers,
 * whatever the AbortSignal says, and the service sends none until it has fetched
 * and analysed every pass. An Earth Search window of a few passes takes longer
 * than that, so fetch would mark a healthy run `retry` every time. Here the only
 * limit is `timeoutMs`, for the whole request.
 */
function send(method, url, headers, body, timeoutMs) {
  const target = new URL(url);
  const lib = target.protocol === 'https:' ? require('https') : require('http');
  return new Promise((resolve, reject) => {
    const req = lib.request(target, { method, headers }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => {
        clearTimeout(timer);
        const status = res.statusCode;
        resolve({ ok: status >= 200 && status < 300, status, text: Buffer.concat(chunks).toString('utf8') });
      });
      res.on('error', (err) => { clearTimeout(timer); reject(err); });
    });
    const timer = setTimeout(() => req.destroy(new Error(`timed out after ${timeoutMs} ms`)), timeoutMs);
    req.on('error', (err) => { clearTimeout(timer); reject(err); });
    if (body !== undefined) req.write(body);
    req.end();
  });
}

function serviceError(message, statusCode) {
  return Object.assign(new Error(message), { statusCode, expose: true });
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

// After 5 consecutive failures, calls fail at once for 30 s (utils/circuitBreaker):
// the satellite job then marks the parcel `retry` without waiting on a dead service.
const breaker = createBreaker('satellite analysis service', {
  unavailableMessage: 'The satellite analysis service is unavailable. Please try again shortly.' });

/**
 * Call the service. Resolves the parsed JSON body on 2xx; rejects with an Error
 * carrying `statusCode` otherwise — unreachable (or an open circuit breaker) 503,
 * rejected token or 5xx 502 (with the service's reason when it gave one, e.g. the
 * imagery source failing), other 4xx pass the service's reason through.
 *
 * `fetchesImagery` gives the call the long timeout the imagery download needs.
 */
function satelliteRequest(method, path, body, options = {}) {
  return breaker.run(() => callSatellite(method, path, body, options));
}

async function callSatellite(method, path, body, { fetchesImagery = false } = {}) {
  const url = `${baseUrl()}/api/v1${path}`;
  const payload = body === undefined ? undefined : JSON.stringify(body);
  const headers = withRequestId({ 'Content-Type': 'application/json', 'X-Service-Token': token() });
  if (payload !== undefined) headers['Content-Length'] = Buffer.byteLength(payload);
  let res;
  try {
    res = await send(method, url, headers, payload, fetchesImagery ? FETCH_TIMEOUT_MS : TIMEOUT_MS);
  } catch (err) {
    console.error('[satellite-service]', method, path, err.code || err.message);
    throw serviceError('The satellite analysis service is unavailable. Please try again shortly.', 503);
  }

  const { text } = res;
  let data = null;
  try {
    data = text ? JSON.parse(text) : null;
  } catch {
    data = null;
  }

  if (res.ok) return data;
  if (res.status === 401) {
    console.error('[satellite-service] service token rejected for', method, path);
    throw serviceError('The satellite analysis service is misconfigured (service token rejected).', 502);
  }
  if (res.status >= 500) {
    console.error('[satellite-service]', res.status, method, path, text.slice(0, 500));
    const why = describe(data);
    throw serviceError(why
      ? `The satellite analysis service could not finish: ${why}`
      : 'The satellite analysis service failed. Please try again.', 502);
  }
  throw serviceError(describe(data) || `Request rejected by the satellite analysis service (${res.status})`, res.status);
}

/**
 * GET /health — open, no token. Says which imagery provider the service runs and,
 * when it cannot run one, why. Rejects with a 503 Error when unreachable.
 */
async function health() {
  let res;
  try {
    res = await fetch(`${baseUrl()}/health`, { signal: AbortSignal.timeout(TIMEOUT_MS) });
  } catch (err) {
    throw serviceError(`The satellite analysis service is unavailable (${err.cause?.code || err.message}).`, 503);
  }
  if (!res.ok) throw serviceError(`The satellite analysis service health check failed (HTTP ${res.status}).`, 502);
  return res.json();
}

module.exports = { satelliteRequest, health, breaker };
