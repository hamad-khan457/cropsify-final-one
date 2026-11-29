/**
 * A circuit breaker per microservice (fault isolation).
 *
 * When a service is down, every request that needs it would otherwise wait for its own
 * timeout - up to 20 s each for the agro service - and pile up. After `threshold`
 * consecutive failures the breaker opens: calls fail at once with a 503 for
 * `coolDownMs`. Then one trial call is let through (half-open): success closes the
 * breaker, failure opens it again for another cool-down.
 *
 * A failure is what says the service itself is unwell: unreachable, timed out, or a
 * 5xx. A 4xx is the service working (it refused this request), and so is an error
 * the client marks `countsAsFailure: false` - e.g. the assistant answering that its
 * language model is not configured. Callers keep their own fallbacks: a breaker that
 * is open looks to them like a service that is unavailable, which they already handle.
 */
const DEFAULTS = { threshold: 5, coolDownMs: 30000 };

const isFailure = (err) => (err.countsAsFailure !== undefined
  ? err.countsAsFailure : !err.statusCode || err.statusCode >= 500);

function createBreaker(name, { threshold = DEFAULTS.threshold, coolDownMs = DEFAULTS.coolDownMs,
  now = Date.now, unavailableMessage } = {}) {
  let state = 'closed';
  let failures = 0;
  let openedAt = 0;
  let trialRunning = false;

  const open = () => {
    if (state !== 'open') console.error(`[circuit] ${name}: open for ${coolDownMs} ms after ${failures} failure(s)`);
    state = 'open';
    openedAt = now();
  };

  function failFast() {
    return Object.assign(new Error(unavailableMessage
      || `The ${name} is temporarily unavailable. Please try again shortly.`), {
      statusCode: 503, expose: true, code: 'SERVICE_UNAVAILABLE', circuitOpen: true, countsAsFailure: false,
    });
  }

  /** Run `fn` (an async call to the service) through the breaker. */
  async function run(fn) {
    if (state === 'open') {
      if (now() - openedAt < coolDownMs) throw failFast();
      state = 'half_open';
    }
    if (state === 'half_open') {
      if (trialRunning) throw failFast();     // one trial at a time
      trialRunning = true;
    }
    const trial = state === 'half_open';
    try {
      const result = await fn();
      if (state !== 'closed') console.error(`[circuit] ${name}: closed again`);
      state = 'closed';
      failures = 0;
      return result;
    } catch (err) {
      if (isFailure(err)) {
        failures += 1;
        if (trial || failures >= threshold) open();
      } else if (trial) {
        state = 'closed';                     // it answered: it is up
        failures = 0;
      }
      throw err;
    } finally {
      if (trial) trialRunning = false;
    }
  }

  return {
    run,
    state: () => (state === 'open' && now() - openedAt >= coolDownMs ? 'half_open' : state),
    /** Back to closed (tests). */
    reset: () => { state = 'closed'; failures = 0; trialRunning = false; },
  };
}

module.exports = { createBreaker, isFailure, DEFAULTS };
