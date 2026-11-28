/**
 * Content moderation (SRS M10 FE-2).
 *
 * Users report; the word list flags; an admin decides — dismiss, warn or hide —
 * with a reason that goes to the audit log. The content's author may appeal a
 * warning or a hide once, and the appeal goes back to the queue.
 *
 * Hiding sets hidden_at and nothing else. The content is still there, so an
 * overturned appeal restores it exactly, and nothing the platform was told is
 * ever lost. Evidence (task proof, receipts, task_events, the risk log) is out
 * of reach by construction: the repository has no entry for it and the
 * database refuses hidden_at on any attachment but a profile photo.
 */
const repo = require('./moderation.repository');
const wordlist = require('./moderation.wordlist');
const { transaction } = require('../../config/database');
const notifications = require('../notifications/notification.service');

/** What a user may report from the app. Support messages reach the queue through the word list. */
const USER_REPORTABLE = ['message', 'profile_photo', 'worker_rating', 'manager_rating', 'task_comment'];

const LABELS = {
  message: 'message',
  profile_photo: 'profile photo',
  worker_rating: 'rating comment',
  manager_rating: 'rating comment',
  support_message: 'support message',
  task_comment: 'task comment',
};

function httpError(statusCode, message, errors) {
  return Object.assign(new Error(message), { statusCode, ...(errors ? { errors } : {}) });
}
const notFound = () => httpError(404, 'Content not found');

/**
 * May this user report this content? Only someone it was shown to, and who it
 * concerns: the other person in the conversation, anyone shown a profile photo,
 * the person a rating comment is about. Anything else is 404 — a 403 would
 * confirm the content exists.
 */
async function canReport(userId, entityType, content) {
  switch (entityType) {
    case 'message':
      return require('../messages/message.service').canSeeThread(userId, content.thread_id);
    case 'profile_photo':
      return require('../users/users.service').canSeeProfilePhoto(content.id);
    case 'worker_rating':
    case 'manager_rating':
      return content.subject_id === userId;
    case 'task_comment':
      return require('../tasks/task.service').canSeeTask(userId, content.task_id);
    default:
      return false;
  }
}

async function report(user, { entityType, entityId, reason }) {
  if (!USER_REPORTABLE.includes(entityType)) throw notFound();
  const content = await repo.findContent(entityType, entityId);
  if (!content || !await canReport(user.sub, entityType, content)) throw notFound();
  if (content.owner_id === user.sub) {
    throw httpError(422, `You cannot report your own ${LABELS[entityType]}`,
      [{ field: 'entityId', message: `You cannot report your own ${LABELS[entityType]}` }]);
  }
  return repo.fileUserReport({
    entityType, entityId, ownerId: content.owner_id, reporterId: user.sub, reason: reason.trim(),
  });
}

/**
 * Run new text past the word list. Called by the modules that write messages
 * and comments, after the write. Never throws: a moderation hiccup must not
 * fail the send, and a missed flag is a smaller harm than a lost message.
 */
async function screen({ entityType, entityId, ownerId, text }) {
  try {
    const terms = wordlist.match(text);
    if (!terms.length) return null;
    return await repo.fileWordListReport({ entityType, entityId, ownerId, terms });
  } catch (err) {
    console.error('[moderation] word-list screen failed:', err.message);
    return null;
  }
}

// ---------------------------------------------------------------------------
// The admin's side
// ---------------------------------------------------------------------------

const QUEUE_STATUSES = {
  queue: ['open', 'appealed'],
  open: ['open'],
  appealed: ['appealed'],
  closed: ['dismissed', 'actioned', 'upheld', 'overturned'],
  all: ['open', 'dismissed', 'actioned', 'appealed', 'upheld', 'overturned'],
};

function contentView(content) {
  if (!content) return null;
  return {
    kind: content.kind,
    text: content.text,
    stars: content.stars ?? null,
    attachmentId: content.attachment_id,
    durationMs: content.duration_ms,
    hidden: Boolean(content.hidden_at),
    hiddenAt: content.hidden_at,
    createdAt: content.created_at,
    contextKind: content.context_kind,
    contextName: content.context_name,
  };
}

async function queue({ status = 'queue', source, entityType, page = 1, limit = 25 }) {
  const safePage = Math.max(1, parseInt(page, 10) || 1);
  const safeLimit = Math.min(100, Math.max(1, parseInt(limit, 10) || 25));
  const { reports, total } = await repo.queue({
    statuses: QUEUE_STATUSES[status] || QUEUE_STATUSES.queue,
    source, entityType, limit: safeLimit, offset: (safePage - 1) * safeLimit,
  });
  // The admin sees the content as written, hidden or not — that is what they judge.
  const withContent = await Promise.all(reports.map(async (r) => ({
    ...r,
    flagged_by: r.source === 'word_list' ? 'flagged by word list' : 'reported by a user',
    content: contentView(await repo.findContent(r.entity_type, r.entity_id)),
  })));
  return {
    reports: withContent,
    summary: await repo.summary(),
    pagination: { total, page: safePage, limit: safeLimit, pages: Math.ceil(total / safeLimit) },
  };
}

async function tell(userId, type, title, body, reportId) {
  if (!userId) return;
  await notifications.notify(userId, type, { title, body, entityType: 'content_report', entityId: reportId });
}

/** Dismiss, warn or hide an open report. The decision, the hide and the audit entry commit together. */
async function resolve(admin, id, { action, reason }) {
  const { recordAudit } = require('../admin/admin.service');
  const note = reason.trim();

  const report = await transaction(async (client) => {
    const r = await repo.findReport(id, client);
    if (!r) throw httpError(404, 'Report not found');
    if (r.status !== 'open') throw httpError(409, `This report is already ${r.status}`);
    if (action === 'warn' && !r.content_owner_id) {
      throw httpError(422, 'Nobody to warn — the author\'s account no longer exists');
    }
    if (action === 'hide' && !await repo.setHidden(client, r.entity_type, r.entity_id, true)) {
      throw httpError(404, 'The content no longer exists');
    }
    await repo.resolve(client, id, {
      status: action === 'dismiss' ? 'dismissed' : 'actioned', action, note, adminId: admin.sub,
    });
    await recordAudit(admin, {
      action: `moderation.${action}`,
      targetType: 'content_report',
      targetId: id,
      reason: note,
      detail: { entityType: r.entity_type, entityId: r.entity_id, ownerId: r.content_owner_id, source: r.source },
    }, client);
    return r;
  });

  const what = LABELS[report.entity_type];
  if (action === 'warn') {
    await tell(report.content_owner_id, 'moderation_warning', `A warning about your ${what}`,
      `${note} You can appeal this once from Settings → Moderation notices.`, id);
  } else if (action === 'hide') {
    await tell(report.content_owner_id, 'moderation_hidden', `Your ${what} was hidden`,
      `${note} You can appeal this once from Settings → Moderation notices.`, id);
  }
  return repo.findReport(id);
}

/** The author asks for a second look. Once only, and only at a warning or a hide. */
async function appeal(user, id, { text }) {
  const r = await repo.findReport(id);
  if (!r || r.content_owner_id !== user.sub || !['warn', 'hide'].includes(r.action)) {
    throw httpError(404, 'Report not found');
  }
  if (r.appealed_at) throw httpError(409, 'You have already appealed this decision');
  if (r.status !== 'actioned') throw httpError(409, 'There is nothing to appeal here');
  try {
    if (!await repo.appeal(id, user.sub, text.trim())) {
      throw httpError(409, 'You have already appealed this decision');
    }
  } catch (err) {
    // Someone reported the same content again meanwhile: one live report per item.
    if (err.code === '23505') throw httpError(409, 'This content is already back with a moderator');
    throw err;
  }
  return repo.findReport(id);
}

/** Uphold or overturn an appeal. Overturning a hide restores the content. */
async function decideAppeal(admin, id, { decision, reason }) {
  const { recordAudit } = require('../admin/admin.service');
  const note = reason.trim();

  const report = await transaction(async (client) => {
    const r = await repo.findReport(id, client);
    if (!r) throw httpError(404, 'Report not found');
    if (r.status !== 'appealed') throw httpError(409, 'There is no open appeal on this report');
    if (decision === 'overturn' && r.action === 'hide') {
      await repo.setHidden(client, r.entity_type, r.entity_id, false);
    }
    await repo.decideAppeal(client, id, {
      status: decision === 'uphold' ? 'upheld' : 'overturned', note, adminId: admin.sub,
    });
    await recordAudit(admin, {
      action: `moderation.${decision}`,
      targetType: 'content_report',
      targetId: id,
      reason: note,
      detail: { entityType: r.entity_type, entityId: r.entity_id, ownerId: r.content_owner_id, action: r.action },
    }, client);
    return r;
  });

  await tell(report.content_owner_id, 'moderation_appeal_decided',
    decision === 'uphold' ? 'Your appeal was not accepted' : 'Your appeal was accepted',
    decision === 'overturn' && report.action === 'hide'
      ? `Your ${LABELS[report.entity_type]} is visible again. ${note}` : note,
    id);
  return repo.findReport(id);
}

/** The caller's own moderation notices, each saying whether it can still be appealed. */
async function mine(user) {
  const rows = await repo.forOwner(user.sub);
  return Promise.all(rows.map(async (r) => ({
    id: r.id,
    entityType: r.entity_type,
    entityLabel: LABELS[r.entity_type],
    action: r.action,
    status: r.status,
    reason: r.resolution_note,
    decidedAt: r.resolved_at,
    appealText: r.appeal_text,
    appealedAt: r.appealed_at,
    appealNote: r.appeal_note,
    appealDecidedAt: r.appeal_resolved_at,
    canAppeal: r.status === 'actioned' && !r.appealed_at,
    content: contentView(await repo.findContent(r.entity_type, r.entity_id)),
  })));
}

/**
 * Asked by the attachments module: may this user open this file because they
 * are an admin reviewing a report about it (a reported profile photo, a
 * reported voice message)? Hidden content stays reviewable this way.
 */
async function adminCanReview(userId, attachmentId) {
  const profile = await require('../users/users.repository').getProfile(userId);
  if (profile?.role !== 'admin') return false;
  return repo.attachmentIsReported(attachmentId);
}

module.exports = {
  USER_REPORTABLE, report, screen, queue, resolve, appeal, decideAppeal, mine, adminCanReview,
};
