const service = require('./message.service');
const { success } = require('../../utils/response.utils');

async function listThreads(req, res, next) {
  try {
    const [threads, unreadTotal] = await Promise.all([
      service.listThreads(req.user.sub),
      service.unreadTotal(req.user.sub),
    ]);
    return success(res, { threads, unreadTotal }, 'Conversations fetched');
  } catch (err) { next(err); }
}

async function openThread(req, res, next) {
  try {
    const thread = await service.openThread(req.user.sub, req.body);
    return success(res, { thread }, 'Conversation opened', 201);
  } catch (err) { next(err); }
}

async function getMessages(req, res, next) {
  try {
    const { thread, messages } = await service.getMessages(req.user.sub, req.params.id, {
      limit: Math.min(parseInt(req.query.limit, 10) || 50, 100),
      before: req.query.before,
    });
    return success(res, { thread, messages }, 'Messages fetched');
  } catch (err) { next(err); }
}

async function sendMessage(req, res, next) {
  try {
    const message = await service.sendMessage(req.user.sub, req.params.id, {
      kind: req.body.kind,
      body: req.body.body,
      attachmentId: req.body.attachmentId,
      durationMs: req.body.durationMs,
    });
    return success(res, { message }, 'Message sent', 201);
  } catch (err) { next(err); }
}

async function markRead(req, res, next) {
  try {
    const updated = await service.markRead(req.user.sub, req.params.id);
    return success(res, { updated }, 'Conversation marked as read');
  } catch (err) { next(err); }
}

async function unreadCount(req, res, next) {
  try {
    return success(res, { unreadTotal: await service.unreadTotal(req.user.sub) });
  } catch (err) { next(err); }
}

async function contacts(req, res, next) {
  try {
    return success(res, { contacts: await service.contacts(req.user.sub) }, 'Contacts fetched');
  } catch (err) { next(err); }
}

module.exports = { listThreads, openThread, getMessages, sendMessage, markRead, unreadCount, contacts };
