/**
 * The circuit breaker every microservice client goes through (utils/circuitBreaker).
 * Pure: a fake clock, no network, no database.
 */
const { createBreaker } = require('../src/utils/circuitBreaker');

const down = () => Promise.reject(Object.assign(new Error('unreachable'), { statusCode: 503 }));
const refused = () => Promise.reject(Object.assign(new Error('bad crop'), { statusCode: 422 }));
const up = () => Promise.resolve('ok');

function breakerAt(t0 = 0) {
  const clock = { t: t0 };
  const breaker = createBreaker('test service', { threshold: 3, coolDownMs: 1000, now: () => clock.t });
  return { breaker, clock };
}

const fail = (breaker, fn) => breaker.run(fn).catch((err) => err);

describe('the circuit breaker', () => {
  beforeEach(() => jest.spyOn(console, 'error').mockImplementation(() => {}));
  afterEach(() => jest.restoreAllMocks());

  it('opens after consecutive failures and then fails fast without calling', async () => {
    const { breaker } = breakerAt();
    for (let i = 0; i < 3; i += 1) await fail(breaker, down);
    expect(breaker.state()).toBe('open');
    const call = jest.fn(up);
    const err = await fail(breaker, call);
    expect(call).not.toHaveBeenCalled();
    expect(err).toMatchObject({ statusCode: 503, expose: true, circuitOpen: true });
    expect(err.message).toBe('The test service is temporarily unavailable. Please try again shortly.');
  });

  it('counts only consecutive failures: a success in between starts again', async () => {
    const { breaker } = breakerAt();
    await fail(breaker, down);
    await fail(breaker, down);
    await breaker.run(up);
    await fail(breaker, down);
    await fail(breaker, down);
    expect(breaker.state()).toBe('closed');
  });

  it('does not count a 4xx, nor an error marked as the service working', async () => {
    const { breaker } = breakerAt();
    const coded = () => Promise.reject(Object.assign(new Error('no model'), { statusCode: 503, countsAsFailure: false }));
    for (let i = 0; i < 5; i += 1) {
      await fail(breaker, refused);
      await fail(breaker, coded);
    }
    expect(breaker.state()).toBe('closed');
  });

  it('lets one trial through after the cool-down: success closes it', async () => {
    const { breaker, clock } = breakerAt();
    for (let i = 0; i < 3; i += 1) await fail(breaker, down);
    clock.t = 1000;
    expect(breaker.state()).toBe('half_open');
    let release;
    const trial = breaker.run(() => new Promise((resolve) => { release = resolve; }));
    const meanwhile = jest.fn(up);
    expect((await fail(breaker, meanwhile)).circuitOpen).toBe(true);   // one trial at a time
    expect(meanwhile).not.toHaveBeenCalled();
    release('ok');
    await expect(trial).resolves.toBe('ok');
    expect(breaker.state()).toBe('closed');
  });

  it('opens again for another cool-down when the trial fails', async () => {
    const { breaker, clock } = breakerAt();
    for (let i = 0; i < 3; i += 1) await fail(breaker, down);
    clock.t = 1000;
    await fail(breaker, down);                          // the trial
    expect(breaker.state()).toBe('open');
    clock.t = 1999;
    expect(breaker.state()).toBe('open');
    clock.t = 2000;
    expect(breaker.state()).toBe('half_open');
  });

  it('passes the service\'s own errors through unchanged', async () => {
    const { breaker } = breakerAt();
    const err = await fail(breaker, refused);
    expect(err).toMatchObject({ statusCode: 422, message: 'bad crop' });
  });
});
