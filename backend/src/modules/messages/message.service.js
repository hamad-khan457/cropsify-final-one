const repo = require('./message.repository');
const { query } = require('../../config/database');
const { assertParcelAccess, resolveAccess } = require('../parcels/parcel.access');
const notifications = require('../notifications/notification.service');

function notFound(what = 'Conversation') {
  return Object.assign(new Error(`${what} not found`), { statusCode: 404 });
}

function invalid(message, field) {
  const err = new Error(message);
  err.statusCode = 422;
  if (field) err.errors = [{ field, message }];
  return err;
}

/**
 * The thread, if the caller may be in it.
 *
 * Two conditions, both required: they are one of the two participants, and they
 * still have access to the parcel. The second matters — a manager whose
 * assignment was revoked keeps their user account, and without the parcel check
 * they would keep reading the conversation about a farm they no longer work on.
 *
 * Failing either is 404 rather than 403: a 403 confirms the thread exists.
 */
async function loadThread(userId, threadId) {
  const thread = await repo.findThreadById(threadId);
  if (!thread) throw notFound();
  if (thread.landowner_id !== userId && thread.manager_id !== userId) throw notFound();

  const access = await resolveAccess(userId, thread.parcel_id);
  if (!access) throw notFound();

  return { thread, access, otherUserId: thread.landowner_id === userId
    ? thread.manager_id : thread.landowner_id };
}

/**
 * Start a conversation, or return the one that already exists.
 *
 * Either side may open it. Whoever calls, the pair is resolved from the parcel:
 * the landowner is its owner, and the manager is either the caller or the person
 * they named. That way a thread can never be created between two people who have
 * no business talking about that parcel.
 */
async function openThread(userId, { parcelId, managerId }) {
  const access = await assertParcelAccess(userId, parcelId, 'read');

  let resolvedManagerId;
  if (access.isOwner) {
    if (!managerId) throw invalid('Say which manager you want to message', 'managerId');
    const managerAccess = await resolveAccess(managerId, parcelId);
    if (!managerAccess || managerAccess.isOwner) {
      throw invalid('That manager is not assigned to this parcel', 'managerId');
    }
    resolvedManagerId = managerId;
  } else {
    // A manager can only ever open a thread with the parcel's own landowner.
    resolvedManagerId = userId;
  }

  return repo.openThread({
    parcelId,
    landownerId: access.ownerId,
    managerId: resolvedManagerId,
  });
}

function listThreads(userId) {
  return repo.listThreads(userId);
}

/** Opening a thread is reading it, so this marks the other side's messages read. */
async function getMessages(userId, threadId, options) {
  const { thread } = await loadThread(userId, threadId);
  const messages = await repo.listMessages(threadId, options);
  await repo.markThreadRead(threadId, userId);
  return { thread, messages };
}

async function sendMessage(userId, threadId, body) {
  const { thread, otherUserId } = await loadThread(userId, threadId);

  const text = (body || '').trim();
  if (!text) throw invalid('Write something before sending', 'body');

  const message = await repo.sendMessage({ threadId, senderId: userId, body: text });

  const [{ rows: sender }, { rows: parcel }] = await Promise.all([
    query('SELECT full_name FROM users WHERE id = $1', [userId]),
    query('SELECT name FROM parcels WHERE id = $1', [thread.parcel_id]),
  ]);

  await notifications.notify(otherUserId, 'message_received', {
    title: `${sender[0]?.full_name || 'A message'} — ${parcel[0]?.name || 'your farm'}`,
    // Enough to decide whether to open it, not the whole message.
    body: text.length > 140 ? `${text.slice(0, 137)}...` : text,
    entityType: 'thread',
    entityId: threadId,
  });

  return message;
}

async function markRead(userId, threadId) {
  await loadThread(userId, threadId);
  return repo.markThreadRead(threadId, userId);
}

const unreadTotal = (userId) => repo.unreadTotal(userId);

module.exports = { openThread, listThreads, getMessages, sendMessage, markRead, unreadTotal };
