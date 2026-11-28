const service = require('./assistant.service');
const { success } = require('../../utils/response.utils');
const { localize } = require('../../utils/i18n.utils');

async function createSession(req, res, next) {
  try {
    const data = await service.createSession(req.user, req.body);
    return success(res, data, 'Conversation started', 201);
  } catch (err) { next(err); }
}

async function listSessions(req, res, next) {
  try {
    return success(res, await service.listSessions(req.user), 'Conversations fetched');
  } catch (err) { next(err); }
}

async function listMessages(req, res, next) {
  try {
    const data = await service.listMessages(req.user, req.params.id, {
      limit: req.query.limit, before: req.query.before });
    return success(res, data, 'Messages fetched');
  } catch (err) { next(err); }
}

async function archiveSession(req, res, next) {
  try {
    await service.archiveSession(req.user, req.params.id);
    return success(res, {}, 'Conversation deleted');
  } catch (err) { next(err); }
}

/**
 * Ask a question. With `Accept: text/event-stream` the answer streams as Server-Sent
 * Events - `meta` (intent, language, route), `token` ({text}) as it is written, then
 * `done` carrying the usual envelope, or `error` with one. Otherwise the reply is the
 * envelope alone, once the answer is complete.
 *
 * A refusal before anything was streamed (404, 429, assistant switched off) is a
 * normal JSON error response with its status, in both modes.
 */
async function sendMessage(req, res, next) {
  const input = { text: req.body.text, scanId: req.body.scanId };
  if (!(req.get('accept') || '').includes('text/event-stream')) {
    try {
      const data = await service.sendMessage(req.user, req.params.id, input);
      return success(res, data, 'Answered', 201);
    } catch (err) { return next(err); }
  }

  let open = false;
  const send = (event, data) => {
    if (!open) {
      open = true;
      res.status(200).set({
        'Content-Type': 'text/event-stream; charset=utf-8',
        'Cache-Control': 'no-cache, no-transform',
        Connection: 'keep-alive',
        'X-Accel-Buffering': 'no',          // nginx: do not hold the stream back
      });
      res.flushHeaders();
    }
    if (!res.writableEnded) res.write(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`);
  };
  try {
    const data = await service.sendMessage(req.user, req.params.id, input, {
      onMeta: (meta) => send('meta', meta),
      onToken: (text) => send('token', { text }),
    });
    send('done', { success: true, message: localize(req, 'Answered'), data });
    return res.end();
  } catch (err) {
    if (!open) return next(err);
    const shown = err.statusCode < 500 || err.expose ? err.message : 'Internal server error';
    console.error('[assistant] failed mid-stream:', err.message);
    send('error', { success: false, message: localize(req, shown) });
    return res.end();
  }
}

module.exports = { createSession, listSessions, listMessages, archiveSession, sendMessage };
