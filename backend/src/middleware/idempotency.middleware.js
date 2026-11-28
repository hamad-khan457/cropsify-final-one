/**
 * Makes a write safe to retry.
 *
 * The app queues field work while offline and sends it when the signal comes
 * back. On a weak connection the request often reaches the server but the reply
 * never reaches the phone — so the phone sends it again. Without this, that is a
 * second check-in, a duplicate expense, the same message twice.
 *
 * With an `Idempotency-Key: <uuid>` header (the queue item's id), the first
 * request runs and its 2xx reply is stored; every later request with the same
 * key gets that stored reply, marked `Idempotent-Replay: true`, and nothing runs
 * twice. A request that fails is forgotten, so its retry runs normally. No
 * header, no change — existing clients are unaffected.
 *
 * Keys are per user, so two people can never collide, and one key cannot be
 * reused for a different request. Mount after `authenticate`.
 */
const repo = require('../modules/idempotency/idempotency.repository');

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function refuse(res, status, message) {
  return res.status(status).json({
    success: false, message, errors: [{ field: 'Idempotency-Key', message }],
  });
}

function idempotent(req, res, next) {
  const key = req.get('Idempotency-Key');
  const userId = req.user?.sub;
  if (!key || !userId) return next();
  if (!UUID.test(key)) return refuse(res, 422, 'Idempotency-Key must be a UUID');

  const path = req.originalUrl.split('?')[0];

  (async () => {
    if (!await repo.claim(userId, key, req.method, path)) {
      const stored = await repo.find(userId, key);
      if (!stored) return next(); // released between the two queries: run it
      if (stored.method !== req.method || stored.path !== path) {
        return refuse(res, 422, 'That Idempotency-Key was already used for a different request');
      }
      if (stored.status_code === 0) {
        return refuse(res, 409, 'This request is still being processed — try again in a moment');
      }
      res.set('Idempotent-Replay', 'true');
      return res.status(stored.status_code).json(stored.response);
    }

    // Capture the reply, then keep it (2xx) or let the key go (anything else).
    let body;
    const json = res.json.bind(res);
    res.json = (payload) => {
      body = payload;
      return json(payload);
    };
    res.on('finish', () => {
      const ok = res.statusCode >= 200 && res.statusCode < 300 && body !== undefined;
      const done = ok
        ? repo.complete(userId, key, res.statusCode, body)
        : repo.release(userId, key);
      done.catch((err) => console.error('[idempotency] could not record', err.message));
    });
    return next();
  })().catch(next);
}

module.exports = { idempotent };
