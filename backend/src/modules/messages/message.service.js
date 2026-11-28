const repo = require('./message.repository');
const { query } = require('../../config/database');
const notifications = require('../notifications/notification.service');
const attachments = require('../attachments/attachment.service');
const realtime = require('../../realtime');

/** The longest voice message accepted: five minutes. */
const MAX_VOICE_MS = 5 * 60 * 1000;

function notFound(what = 'Conversation') {
  return Object.assign(new Error(`${what} not found`), { statusCode: 404 });
}

function invalid(message, field) {
  const err = new Error(message);
  err.statusCode = 422;
  if (field) err.errors = [{ field, message }];
  return err;
}

/** The two people in a thread, whichever kind it is. */
function participants(thread) {
  return thread.kind === 'manager_worker'
    ? [thread.manager_id, thread.worker_user_id]
    : [thread.landowner_id, thread.manager_id];
}

/**
 * The thread, if the caller may be in it.
 *
 * Two conditions, both required: they are one of the two participants, and the
 * relationship behind the thread still stands (the manager still assigned; the
 * worker still on the parcel). A revoked manager keeps their account, and
 * without the second check they would keep reading about a farm they no longer
 * work on.
 *
 * Failing either is 404 rather than 403: a 403 confirms the thread exists.
 */
async function loadThread(userId, threadId) {
  const thread = await repo.findThreadById(threadId);
  if (!thread) throw notFound();
  const people = participants(thread);
  if (!people.includes(userId)) throw notFound();
  if (!await repo.canSeeThread(threadId, userId)) throw notFound();

  return { thread, otherUserId: people[0] === userId ? people[1] : people[0] };
}

/**
 * Start a conversation, or return the one that already exists.
 *
 * Who may talk to whom follows the chain of responsibility on the parcel:
 *   landowner ↔ manager   (the parcel's owner and a manager assigned to it)
 *   manager   ↔ worker    (an assigned manager and a worker on that parcel with
 *                          a Cropsify account)
 * A landowner and a worker never share a thread — the manager is between them.
 * The pair is always resolved from the parcel, so a thread can never be created
 * between two people with no business talking about it.
 *
 * `managerId` is the older name for the other person, still accepted.
 */
async function openThread(userId, { parcelId, userId: otherId, managerId }) {
  const field = otherId === undefined && managerId !== undefined ? 'managerId' : 'userId';
  const other = otherId ?? managerId;

  const parcel = await repo.parcelOwner(parcelId);
  if (!parcel) throw notFound('Parcel');

  const callerIsOwner = parcel.owner_id === userId;
  const callerIsManager = !callerIsOwner && await repo.isManagerOfParcel(userId, parcelId);
  const callerIsWorker = !callerIsOwner && !callerIsManager
    && await repo.isWorkerOnParcel(userId, parcelId);
  if (!callerIsOwner && !callerIsManager && !callerIsWorker) throw notFound('Parcel');

  if (callerIsOwner) {
    if (!other) throw invalid('Say which manager you want to message', field);
    if (!await repo.isManagerOfParcel(other, parcelId)) {
      // Covers a worker too: the landowner reaches workers through the manager.
      throw invalid('You can message the managers assigned to this parcel — that person is not one', field);
    }
    return openPairThread({
      kind: 'landowner_manager', parcelId, landownerId: userId, managerId: other,
    });
  }

  if (callerIsManager) {
    // No one named, or the owner named: the landowner conversation.
    if (!other || other === parcel.owner_id) {
      return openPairThread({
        kind: 'landowner_manager', parcelId, landownerId: parcel.owner_id, managerId: userId,
      });
    }
    if (!await repo.isWorkerOnParcel(other, parcelId)) {
      throw invalid('That person is not a worker on this parcel with a Cropsify account', field);
    }
    return openPairThread({
      kind: 'manager_worker', parcelId, managerId: userId, workerUserId: other,
    });
  }

  // A worker talks to the parcel's managers only.
  if (!other) throw invalid('Say which manager you want to message', field);
  if (!await repo.isManagerOfParcel(other, parcelId)) {
    throw invalid('That person is not a manager of this parcel', field);
  }
  return openPairThread({
    kind: 'manager_worker', parcelId, managerId: other, workerUserId: userId,
  });
}

/**
 * The pair's conversation: the one they already have on any parcel, or a new
 * one on this parcel. The caller has already been checked against `parcelId`,
 * so if the existing thread sits on a parcel one of them has since lost, it is
 * moved here rather than forked.
 */
async function openPairThread(pair) {
  const existing = await repo.findPairThread(pair);
  if (!existing) return repo.openThread(pair);
  if (existing.parcel_id === pair.parcelId) return existing;
  const [a, b] = participants(existing);
  const bothStillSee = await repo.canSeeThread(existing.id, a)
    && await repo.canSeeThread(existing.id, b);
  return bothStillSee ? existing : repo.moveThreadToParcel(existing.id, pair.parcelId);
}

function listThreads(userId) {
  return repo.listThreads(userId);
}

/** Everyone the caller may start a conversation with (see repo.contacts). */
function contacts(userId) {
  return repo.contacts(userId);
}

/** Opening a thread is reading it, so this marks the other side's messages read. */
async function getMessages(userId, threadId, options) {
  const { thread } = await loadThread(userId, threadId);
  const messages = await repo.listMessages(threadId, options);
  await repo.markThreadRead(threadId, userId);
  return { thread, messages };
}

const fmtDuration = (ms) => {
  const s = Math.round(ms / 1000);
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
};

/**
 * Send a text or a voice message.
 *
 * A voice message is an audio file the sender uploaded first
 * (POST /attachments, kind voice_message) plus its length. The upload must be
 * theirs and must be a voice recording — nobody can send someone else's file,
 * or a receipt photo dressed up as a voice note.
 */
async function sendMessage(userId, threadId, { kind = 'text', body, attachmentId, durationMs } = {}) {
  const { thread, otherUserId } = await loadThread(userId, threadId);

  let message;
  let preview;
  if (kind === 'voice') {
    if (!attachmentId) throw invalid('Record a voice message first', 'attachmentId');
    let attachment;
    try {
      attachment = await attachments.getForUser(attachmentId, userId);
    } catch {
      throw invalid('That recording was not found', 'attachmentId');
    }
    if (attachment.uploaded_by !== userId || attachment.kind !== 'voice_message') {
      throw invalid('That file is not a voice recording', 'attachmentId');
    }
    const ms = Number(durationMs);
    if (!Number.isFinite(ms) || ms <= 0 || ms > MAX_VOICE_MS) {
      throw invalid('A voice message can be up to 5 minutes long', 'durationMs');
    }
    message = await repo.sendMessage({
      threadId, senderId: userId, kind: 'voice', body: '', attachmentId, durationMs: Math.round(ms),
    });
    preview = `Voice message (${fmtDuration(ms)})`;
  } else {
    const text = (body || '').trim();
    if (!text) throw invalid('Write something before sending', 'body');
    message = await repo.sendMessage({ threadId, senderId: userId, kind: 'text', body: text });
    await require('../moderation/moderation.service').screen({
      entityType: 'message', entityId: message.id, ownerId: userId, text,
    });
    // Enough to decide whether to open it, not the whole message.
    preview = text.length > 140 ? `${text.slice(0, 137)}...` : text;
  }

  const [{ rows: sender }, { rows: parcel }] = await Promise.all([
    query('SELECT full_name FROM users WHERE id = $1', [userId]),
    query('SELECT name FROM parcels WHERE id = $1', [thread.parcel_id]),
  ]);

  await deliverLive(otherUserId, { ...message, sender_name: sender[0]?.full_name ?? null });

  await notifications.notify(otherUserId, 'message_received', {
    title: `${sender[0]?.full_name || 'A message'} — ${parcel[0]?.name || 'your farm'}`,
    body: preview,
    entityType: 'thread',
    entityId: threadId,
  });

  return message;
}

/**
 * Put the message on the other person's screen now, if their app is open
 * (`message.new`, same shape as a row of GET /threads/:id). Only while they
 * can still see the thread: a manager whose assignment was revoked does not
 * keep receiving the conversation live. The sender's own app already has it.
 *
 * Best effort — the message is saved, and an app that misses this reads it on
 * its next load — so a failure here never fails the send.
 */
async function deliverLive(recipientId, message) {
  try {
    if (!await repo.canSeeThread(message.thread_id, recipientId)) return;
    await realtime.sendToUser(recipientId, 'message.new', { threadId: message.thread_id, message });
  } catch (err) {
    console.error('[messages] live delivery failed:', err.message);
  }
}

async function markRead(userId, threadId) {
  await loadThread(userId, threadId);
  return repo.markThreadRead(threadId, userId);
}

/**
 * May this user play this voice recording? Yes if it was sent in a conversation
 * they are (still) part of. Asked by the attachments module.
 */
async function canHearVoice(userId, attachmentId) {
  const threadId = await repo.threadOfAttachment(attachmentId);
  if (!threadId) return false;
  try {
    await loadThread(userId, threadId);
    return true;
  } catch {
    return false;
  }
}

const unreadTotal = (userId) => repo.unreadTotal(userId);

/** Is the caller (still) in this conversation? Asked by moderation before accepting a report. */
async function canSeeThread(userId, threadId) {
  try {
    await loadThread(userId, threadId);
    return true;
  } catch {
    return false;
  }
}

module.exports = {
  openThread, listThreads, contacts, getMessages, sendMessage, markRead, unreadTotal,
  canHearVoice, canSeeThread, participants, MAX_VOICE_MS,
};
