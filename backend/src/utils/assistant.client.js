/**
 * HTTP client for the assistant microservice (ml/assistant-service, SRS Module 9):
 * the language and intent classifier, the knowledge base, and the RAG answer through
 * the language model, which only that service talks to.
 *
 *   ASSISTANT_SERVICE_URL     http://assistant-service:8002 in Docker
 *   ASSISTANT_SERVICE_TOKEN   must match the service's ASSISTANT_SERVICE_TOKEN
 *
 * Every call carries the token and the request's X-Request-ID, and goes through one
 * circuit breaker: when the service keeps failing, calls fail at once with a 503
 * instead of each waiting for its timeout. The assistant's own fallbacks (the
 * classifier's) treat that like any other outage.
 */
const { createBreaker } = require('./circuitBreaker');
const { withRequestId } = require('./requestContext');

const baseUrl = () => (process.env.ASSISTANT_SERVICE_URL || 'http://127.0.0.1:8002').replace(/\/+$/, '');
const token = () => process.env.ASSISTANT_SERVICE_TOKEN || '';
const TIMEOUT_MS = () => parseInt(process.env.ASSISTANT_SERVICE_TIMEOUT_MS || '30000', 10);
// A streamed answer: the rewrite, the search and the whole answer.
const STREAM_TIMEOUT_MS = () => parseInt(process.env.ASSISTANT_STREAM_TIMEOUT_MS || '90000', 10);

const UNAVAILABLE = 'The assistant is unavailable. Please try again shortly.';
const breaker = createBreaker('assistant service', { unavailableMessage: UNAVAILABLE });

const configured = () => Boolean(token().trim());

function serviceError(message, statusCode, extra = {}) {
  return Object.assign(new Error(message), { statusCode, expose: true, ...extra });
}

// FastAPI puts the reason in `detail`: a string, {message, code} from this service's
// own errors, or a list of validation errors.
function describe(payload) {
  const detail = payload && payload.detail;
  if (typeof detail === 'string') return { message: detail };
  if (detail && typeof detail === 'object' && !Array.isArray(detail)) {
    return { message: detail.message, code: detail.code };
  }
  if (Array.isArray(detail)) {
    return { message: detail.map((d) => {
      const where = (d.loc || []).filter((p) => p !== 'body').join('.');
      return where ? `${where}: ${d.msg}` : d.msg;
    }).join('; ') };
  }
  return {};
}

/** The error for a non-2xx answer. A coded answer is the service working, not failing. */
function errorFor(status, text, path) {
  let data = null;
  try { data = text ? JSON.parse(text) : null; } catch { data = null; }
  const { message, code } = describe(data);
  if (status === 401) {
    console.error('[assistant-service] service token rejected for', path);
    return serviceError('The assistant is misconfigured.', 502);
  }
  if (code) return serviceError(message, status, { code, countsAsFailure: false });
  if (status >= 500) {
    console.error('[assistant-service]', status, path, text.slice(0, 500));
    return serviceError('The assistant failed. Please try again.', 502);
  }
  return serviceError(message || `Request rejected by the assistant service (${status})`, status);
}

async function send(method, path, body, timeoutMs, accept = 'application/json') {
  try {
    return await fetch(`${baseUrl()}/api/v1${path}`, {
      method,
      headers: withRequestId({ 'Content-Type': 'application/json', Accept: accept, 'X-Service-Token': token() }),
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch (err) {
    console.error('[assistant-service]', method, path, err.cause?.code || err.message);
    throw serviceError(UNAVAILABLE, 503);
  }
}

/** A JSON call. Resolves the service's JSON body. */
function assistantRequest(method, path, { body, timeoutMs = TIMEOUT_MS() } = {}) {
  return breaker.run(async () => {
    const res = await send(method, path, body, timeoutMs);
    const text = await res.text();
    if (!res.ok) throw errorFor(res.status, text, path);
    return text ? JSON.parse(text) : null;
  });
}

/** Server-sent events from a fetch body: yields { event, data } with `data` parsed. */
async function* events(body) {
  const decoder = new TextDecoder();
  let buffer = '';
  for await (const chunk of body) {
    buffer += decoder.decode(chunk, { stream: true }).replace(/\r\n/g, '\n');
    let end;
    while ((end = buffer.indexOf('\n\n')) >= 0) {
      const block = buffer.slice(0, end);
      buffer = buffer.slice(end + 2);
      let event = 'message';
      const data = [];
      for (const line of block.split('\n')) {
        if (line.startsWith('event:')) event = line.slice(6).trim();
        else if (line.startsWith('data:')) data.push(line.slice(5).trim());
      }
      if (data.length) yield { event, data: JSON.parse(data.join('\n')) };
    }
  }
}

/**
 * A streamed answer (POST /answer/knowledge). `onToken` hears the text as it is
 * written; resolves with the `done` event's answer. An `error` event - the language
 * model failing mid-answer - rejects with its status; it is the service working, so
 * it does not count against the breaker.
 */
function assistantStream(path, body, { onToken, timeoutMs = STREAM_TIMEOUT_MS() } = {}) {
  return breaker.run(async () => {
    const res = await send('POST', path, body, timeoutMs, 'text/event-stream');
    if (!res.ok) throw errorFor(res.status, await res.text(), path);
    try {
      for await (const { event, data } of events(res.body)) {
        if (event === 'token') { if (onToken && data.text) onToken(data.text); }
        else if (event === 'done') return data;
        else if (event === 'error') {
          throw serviceError(data.message || 'The assistant could not answer.', data.status || 502,
            { code: data.code, countsAsFailure: false });
        }
      }
    } catch (err) {
      if (err.statusCode) throw err;
      console.error('[assistant-service] stream broken:', path, err.cause?.code || err.message);
      throw serviceError('The assistant\'s answer was cut off.', 502);
    }
    throw serviceError('The assistant\'s answer was cut off.', 502);
  });
}

/** For the admin Integrations check: one real one-token call through the service. */
async function checkLanguageModel() {
  const out = await assistantRequest('POST', '/llm/check', { timeoutMs: 20000 });
  return `Assistant service up, language model: ${out.detail}`;
}

module.exports = { assistantRequest, assistantStream, checkLanguageModel, configured, breaker };
