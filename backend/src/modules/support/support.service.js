/**
 * Help & support: the help centre, requests to the Cropsify team, and the
 * team's side of the conversation in the admin panel.
 *
 * What the server decides, not the phone: a request's priority (from its topic,
 * raised by what it says), its status, and every timestamp. The phone's own
 * report about itself (diagnostics) is accepted, but only the known keys, and
 * only as short strings, numbers and booleans.
 */
const repo = require('./support.repository');
const attachmentRepo = require('../attachments/attachment.repository');
const usersRepo = require('../users/users.repository');
const notificationService = require('../notifications/notification.service');
const mailer = require('../../utils/email.utils');

/** Requests one person may have waiting at once. More is almost always a duplicate. */
const MAX_ACTIVE = 5;

/**
 * Each topic's starting priority. Locked out, or charged without getting Pro,
 * stops someone using the product at all; a question about the map does not.
 */
const TOPIC_PRIORITY = {
  account: 'urgent',
  billing: 'urgent',
  app_problem: 'medium',
  sync: 'medium',
  tasks: 'medium',
  attendance_wages: 'medium',
  finance: 'medium',
  farm: 'low',
  feedback: 'low',
  other: 'low',
};
const TOPICS = Object.keys(TOPIC_PRIORITY);

// Raise, never lower: a request filed under "other" that says the money went
// and Pro did not arrive is still urgent.
const URGENT_WORDS = /(can'?t|cannot|unable to) (log ?in|sign ?in)|locked|charged|money (was )?(cut|deducted|taken)|paid but|lost (all )?(my )?data|data (is )?(gone|lost|deleted)|hacked|someone else/i;
const MEDIUM_WORDS = /crash|not working|doesn'?t work|error|stuck|not (syncing|sending|loading)|won'?t (open|load)/i;

const RANK = { low: 0, medium: 1, urgent: 2 };

function priorityFor(topic, text) {
  let p = TOPIC_PRIORITY[topic] || 'low';
  if (URGENT_WORDS.test(text)) p = 'urgent';
  else if (MEDIUM_WORDS.test(text) && RANK[p] < RANK.medium) p = 'medium';
  return p;
}

/** The diagnostics the app may send, and nothing else. */
const DIAGNOSTIC_KEYS = [
  'device', 'os', 'appVersion', 'lang', 'online', 'lastSyncedAt', 'pendingSync',
  'failedSync', 'pushEnabled', 'screen',
];

function cleanDiagnostics(raw) {
  const out = {};
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return out;
  for (const key of DIAGNOSTIC_KEYS) {
    const v = raw[key];
    if (typeof v === 'string') out[key] = v.slice(0, 120);
    else if (typeof v === 'number' && Number.isFinite(v)) out[key] = v;
    else if (typeof v === 'boolean') out[key] = v;
  }
  return out;
}

function httpError(statusCode, message, extra = {}) {
  return Object.assign(new Error(message), { statusCode, ...extra });
}

const notFound = () => httpError(404, 'Request not found');

/** Where to reach a person — from the server's settings, so it changes without an app release. */
function contact() {
  return {
    email: process.env.SUPPORT_EMAIL || 'support@cropsify.pk',
    phone: process.env.SUPPORT_PHONE || '+923001234567',
    hours: process.env.SUPPORT_HOURS || 'Mon–Sat, 9 AM – 6 PM',
  };
}

/** A photo must be the sender's own upload, of the support kind. */
async function checkPhoto(attachmentId, userId) {
  if (!attachmentId) return null;
  const a = await attachmentRepo.findById(attachmentId);
  if (!a || a.uploaded_by !== userId || a.kind !== 'support_photo') {
    throw httpError(422, 'That photo could not be attached', {
      errors: [{ field: 'attachmentId', message: 'Upload the photo again and retry' }],
    });
  }
  return attachmentId;
}

// ---------------------------------------------------------------------------
// The user's side
// ---------------------------------------------------------------------------

/** Everything the Help & support page opens with. */
async function home(user) {
  const [faqs, active] = await Promise.all([
    repo.faqsForRole(user.role),
    repo.countActive(user.sub),
  ]);
  return { contact: contact(), faqs, activeTickets: active };
}

async function createTicket(user, body) {
  if (await repo.countActive(user.sub) >= MAX_ACTIVE) {
    throw httpError(429, `You already have ${MAX_ACTIVE} open requests. Reply on one of them, or call us.`,
      { details: { code: 'TOO_MANY_REQUESTS' } });
  }
  const attachmentId = await checkPhoto(body.attachmentId, user.sub);
  const ticket = await repo.createTicket({
    userId: user.sub,
    topic: body.topic,
    subject: body.subject,
    priority: priorityFor(body.topic, `${body.subject} ${body.message}`),
    diagnostics: { ...cleanDiagnostics(body.diagnostics), role: user.role },
    message: body.message,
    attachmentId,
  });
  const created = await getTicket(user, ticket.id);
  await screenForModeration(user.sub, created.messages[0]);
  return created;
}

async function listTickets(user) {
  return repo.listForUser(user.sub);
}

/** One request with its conversation — the owner's only. Anyone else gets 404. */
async function getTicket(user, id) {
  const ticket = await repo.findTicket(id);
  if (!ticket || ticket.user_id !== user.sub) throw notFound();
  return { ...publicTicket(ticket), messages: await repo.messages(id) };
}

async function reply(user, id, body) {
  const ticket = await repo.findTicket(id);
  if (!ticket || ticket.user_id !== user.sub) throw notFound();
  const attachmentId = await checkPhoto(body.attachmentId, user.sub);
  const { message } = await repo.addMessage(id, { authorId: user.sub, fromStaff: false, body: body.body, attachmentId });
  await screenForModeration(user.sub, message);
  return getTicket(user, id);
}

async function rate(user, id, { rating, note }) {
  const ticket = await repo.findTicket(id);
  if (!ticket || ticket.user_id !== user.sub) throw notFound();
  if (ticket.status !== 'resolved') {
    throw httpError(409, 'You can rate a request once it is resolved');
  }
  await repo.rate(id, rating, note);
  return getTicket(user, id);
}

/** The word list reads what users write to the team too (FE-2); staff replies are not screened. */
async function screenForModeration(userId, message) {
  if (!message) return;
  await require('../moderation/moderation.service').screen({
    entityType: 'support_message', entityId: message.id, ownerId: userId, text: message.body,
  });
}

/** The user does not need the team's view of them (name, phone) echoed back. */
function publicTicket(t) {
  const { user_name, user_email, user_phone, user_role, ...rest } = t;
  return rest;
}

/** Who may open a support photo: whoever sent it, and the Cropsify team. */
async function canSeePhoto(userId, attachmentId) {
  if (await repo.photoOwnedBy(attachmentId, userId)) return true;
  const profile = await usersRepo.getProfile(userId);
  return profile?.role === 'admin' && await repo.isSupportPhoto(attachmentId);
}

// ---------------------------------------------------------------------------
// The team's side (admin panel)
// ---------------------------------------------------------------------------

async function adminQueue(filters) {
  const [rows, s] = await Promise.all([repo.queue(filters), repo.summary()]);
  return {
    tickets: rows.map(({ total, ...t }) => t),
    total: rows[0]?.total ?? 0,
    summary: {
      open: s.open,
      answered: s.answered,
      urgentOpen: s.urgent_open,
      avgRating: s.avg_rating === null ? null : Number(s.avg_rating),
      rated: s.rated,
    },
  };
}

async function adminTicket(id) {
  const ticket = await repo.findTicket(id);
  if (!ticket) throw notFound();
  return { ...ticket, messages: await repo.messages(id) };
}

async function adminReply(adminId, id, { body }) {
  const ticket = await repo.findTicket(id);
  if (!ticket) throw notFound();
  await repo.addMessage(id, { authorId: adminId, fromStaff: true, body });

  await notificationService.notify(ticket.user_id, 'support_reply', {
    title: `Cropsify support replied — #${ticket.ref}`,
    body: body.length > 140 ? `${body.slice(0, 137)}…` : body,
    entityType: 'support_ticket',
    entityId: ticket.id,
  });
  // An email copy, for anyone who does not open the app often. Its failure must
  // not undo the reply: the answer is already in the app.
  if (ticket.user_email) {
    mailer.sendSupportReplyEmail(ticket.user_email, {
      name: ticket.user_name, ref: ticket.ref, subject: ticket.subject, reply: body,
    }).catch((err) => console.error('[support] reply email failed', err.message));
  }
  return adminTicket(id);
}

/** Close a request, with an optional last word, and ask how it went. */
async function adminResolve(adminId, id, { note } = {}) {
  const ticket = await repo.findTicket(id);
  if (!ticket) throw notFound();
  if (ticket.status === 'resolved') throw httpError(409, 'This request is already resolved');
  if (note) await repo.addMessage(id, { authorId: adminId, fromStaff: true, body: note });
  await repo.resolve(id);

  await notificationService.notify(ticket.user_id, 'support_resolved', {
    title: `Request #${ticket.ref} resolved`,
    body: 'How did we do? Tap to rate the help you got.',
    entityType: 'support_ticket',
    entityId: ticket.id,
  });
  return adminTicket(id);
}

async function adminFaqs() {
  return repo.allFaqs();
}

async function adminCreateFaq(adminId, f) {
  const slug = f.slug || `${f.category}-${Date.now().toString(36)}`;
  try {
    return await repo.insertFaq({
      ...f,
      slug,
      roles: f.roles,
      questionUr: f.questionUr || null,
      answerUr: f.answerUr || null,
      sortOrder: f.sortOrder ?? 100,
      isPublished: f.isPublished ?? true,
    }, adminId);
  } catch (err) {
    if (err.code === '23505') {
      throw httpError(409, 'An FAQ with that slug already exists', {
        errors: [{ field: 'slug', message: 'Choose another slug' }],
      });
    }
    throw err;
  }
}

async function adminUpdateFaq(adminId, id, f) {
  const row = await repo.updateFaq(id, f, adminId);
  if (!row) throw httpError(404, 'FAQ not found');
  return row;
}

module.exports = {
  TOPICS, MAX_ACTIVE, priorityFor, cleanDiagnostics, contact,
  home, createTicket, listTickets, getTicket, reply, rate, canSeePhoto,
  adminQueue, adminTicket, adminReply, adminResolve, adminFaqs, adminCreateFaq, adminUpdateFaq,
};
