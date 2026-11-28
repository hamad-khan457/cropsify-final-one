/**
 * Announcements (SRS FR10.14): an admin's notice to one or more roles.
 *
 * It reaches people twice: once as a notification when its window opens
 * (push, through notify(), so quiet hours and channel switches apply as they do
 * to everything else), and as a banner in the app until it ends or they dismiss
 * it. A worker reads it in Urdu (FR1.34) when the admin wrote an Urdu body.
 */
const repo = require('./announcement.repository');
const { transaction } = require('../../config/database');
const notifications = require('../notifications/notification.service');

function httpError(statusCode, message, errors) {
  return Object.assign(new Error(message), { statusCode, ...(errors ? { errors } : {}) });
}

/** A worker's app is Urdu unless they chose English; everyone else's is English unless they chose Urdu. */
function readsUrdu(role, lang) {
  return (lang || (role === 'worker' ? 'ur' : 'en')) === 'ur';
}

/** The text this person is shown. The English body stands in when no Urdu was written. */
function localise(a, role, lang) {
  const urdu = readsUrdu(role, lang) && Boolean(a.body_ur && a.body_ur.trim());
  return {
    id: a.id,
    title: a.title,
    body: urdu ? a.body_ur : a.body,
    lang: urdu ? 'ur' : 'en',
    startsAt: a.starts_at,
    endsAt: a.ends_at,
  };
}

/** Notify everyone it is for. Returns how many were told. */
async function push(announcement) {
  const people = await repo.recipients(announcement.target_roles);
  let notified = 0;
  for (const person of people) {
    const text = localise(announcement, person.role, person.lang);
    const out = await notifications.notify(person.id, 'announcement', {
      title: announcement.title, body: text.body, entityType: 'announcement', entityId: announcement.id,
    });
    if (out) notified += 1;
  }
  return notified;
}

async function publish(admin, body) {
  const { recordAudit } = require('../admin/admin.service');
  const startsAt = body.startsAt ? new Date(body.startsAt) : null;
  const endsAt = body.endsAt ? new Date(body.endsAt) : null;
  if (endsAt && endsAt <= (startsAt || new Date())) {
    throw httpError(422, 'The end must be after the start',
      [{ field: 'endsAt', message: 'The end must be after the start' }]);
  }
  const roles = [...new Set(body.targetRoles)];

  const created = await transaction(async (client) => {
    const a = await repo.insert(client, {
      title: body.title.trim(), body: body.body.trim(), bodyUr: body.bodyUr?.trim(),
      targetRoles: roles, startsAt, endsAt, createdBy: admin.sub,
    });
    await recordAudit(admin, {
      action: 'announcement.publish',
      targetType: 'announcement',
      targetId: a.id,
      reason: body.reason?.trim() || null,
      detail: { title: a.title, targetRoles: roles, startsAt: a.starts_at, endsAt: a.ends_at },
    }, client);
    return a;
  });

  // Started already: push now. Scheduled for later: the push_announcements job
  // pushes it when the window opens.
  const [due] = await repo.claimDue([created.id]);
  const notified = due ? await push(due) : 0;
  return { announcement: await repo.findById(created.id), notified };
}

async function end(admin, id, { reason }) {
  const { recordAudit } = require('../admin/admin.service');
  return transaction(async (client) => {
    const a = await repo.endNow(client, id);
    if (!a) {
      if (!await repo.findById(id)) throw httpError(404, 'Announcement not found');
      throw httpError(409, 'This announcement has already ended');
    }
    await recordAudit(admin, {
      action: 'announcement.end', targetType: 'announcement', targetId: id, reason: reason.trim(),
      detail: { title: a.title },
    }, client);
    return a;
  });
}

const list = () => repo.list();

/** The caller's banners, in the language they read. */
async function active(user) {
  const [rows, lang] = await Promise.all([repo.activeFor(user.sub, user.role), repo.langOf(user.sub)]);
  return rows.map((a) => localise(a, user.role, lang));
}

/** Dismissing one that was never shown to the caller is 404, like any other row they cannot see. */
async function dismiss(user, id) {
  const a = await repo.findById(id);
  if (!a || !a.target_roles.includes(user.role)) throw httpError(404, 'Announcement not found');
  await repo.dismiss(id, user.sub);
}

/** The job: push every announcement whose window has opened since the last run. */
async function pushDue() {
  const due = await repo.claimDue();
  let notified = 0;
  for (const a of due) notified += await push(a);
  return { announcements: due.length, notified };
}

module.exports = { publish, end, list, active, dismiss, pushDue, localise };
