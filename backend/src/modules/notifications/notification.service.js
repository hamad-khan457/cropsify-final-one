/**
 * The one way anything in this codebase tells a user something.
 *
 * Modules call notify(); nobody writes the notifications table directly. That is
 * what keeps the delivery rules — channel toggles, quiet hours, which alerts are
 * urgent enough to ignore them — in one readable place instead of spread across
 * every feature that happens to send something.
 *
 * The in-app row is always written. Preferences govern *delivery channels*, not
 * whether the event is recorded: a landowner who muted push still needs to find
 * the expense in their feed. Suppressing the row would lose information the user
 * is entitled to.
 */
const repo = require('./notification.repository');
const usersRepo = require('../users/users.repository');
// The modules, not destructured, so tests can stand in for Firebase and Twilio.
const pushProvider = require('./push.provider');
const smsProvider = require('./sms.provider');

/**
 * Every notification type, with the severity that decides whether it may wake
 * someone during quiet hours. Adding a type here is the only place it is declared.
 *
 *   'routine'  - respects quiet hours
 *   'urgent'   - ignores them. Reserved for things that lose their value if held:
 *                extreme weather before it hits, a critical crop anomaly, security.
 */
const TYPES = {
  // Phase 1-2 — managers and tasks
  task_assigned:        { severity: 'routine' },
  task_submitted:       { severity: 'routine' },
  task_approved:        { severity: 'routine' },
  task_rejected:        { severity: 'routine' },
  task_cancelled:       { severity: 'routine' },
  task_updated:         { severity: 'routine' },
  task_overdue:         { severity: 'routine' },
  task_escalated:       { severity: 'urgent'  },
  // M5 FE-3: the other party commented on a task.
  task_comment:         { severity: 'routine' },
  // FR5.21: a worker finished a job, with the photo — told to the manager.
  job_completed:        { severity: 'routine' },
  manager_assigned:     { severity: 'routine' },
  manager_invited:      { severity: 'routine' },
  manager_unassigned:   { severity: 'routine' },
  salary_paid:          { severity: 'routine' },
  salary_changed:       { severity: 'routine' },
  // A landowner's salary change waits for the manager's answer.
  salary_change_proposed: { severity: 'routine' },
  salary_change_withdrawn:{ severity: 'routine' },
  salary_change_accepted: { severity: 'routine' },
  salary_change_declined: { severity: 'routine' },
  // Paying a manager through Cropsify (payouts module)
  payout_collected:     { severity: 'routine' },
  payout_incoming:      { severity: 'routine' },
  payout_sent:          { severity: 'routine' },
  payout_issue:         { severity: 'routine' },
  payout_resolved:      { severity: 'routine' },
  payout_payment_failed:{ severity: 'routine' },
  // Paying workers through Cropsify (wages module)
  wage_request:         { severity: 'routine' },
  wage_incoming:        { severity: 'routine' },
  wage_sent:            { severity: 'routine' },
  wage_issue:           { severity: 'routine' },
  wage_resolved:        { severity: 'routine' },
  // Where a manager's money goes changed: a security event, never held back.
  payout_account_changed:{ severity: 'urgent' },
  // Phase 3 — money
  expense_submitted:    { severity: 'routine' },
  expense_approved:     { severity: 'routine' },
  expense_rejected:     { severity: 'routine' },
  budget_threshold:     { severity: 'urgent'  },
  // Phase 5-8 — the rest
  message_received:     { severity: 'routine' },
  calendar_activity_due:{ severity: 'routine' },
  calendar_rescheduled: { severity: 'routine' },
  plan_started:         { severity: 'routine' },
  plan_awaiting_manager:{ severity: 'routine' },
  crop_suggestion:      { severity: 'routine' },
  weather_alert:        { severity: 'urgent'  },
  satellite_anomaly:    { severity: 'urgent'  },
  // The recovery agent's verdict that a patch marked fixed really recovered.
  // Good news keeps until morning; "still stressed" goes as satellite_anomaly.
  satellite_verified:   { severity: 'routine' },
  disease_detected:     { severity: 'urgent'  },
  daily_briefing:       { severity: 'routine' },
  // The AI farm agent (migration 068): what it did, and what waits for approval.
  agent_action:         { severity: 'routine' },
  agent_approval:       { severity: 'routine' },
  security_alert:       { severity: 'urgent'  },
  // Billing & plan
  billing_activated:    { severity: 'routine' },
  billing_ending:       { severity: 'routine' },
  billing_payment_failed:{ severity: 'routine' },
  billing_expiring:     { severity: 'routine' },
  billing_expired:      { severity: 'routine' },
  // Help & support
  support_reply:        { severity: 'routine' },
  support_resolved:     { severity: 'routine' },
  // Admin panel (M10)
  moderation_warning:   { severity: 'routine' },
  moderation_hidden:    { severity: 'routine' },
  moderation_appeal_decided: { severity: 'routine' },
  announcement:         { severity: 'routine' },
};

// Pakistan is UTC+5 year-round with no daylight saving, and the product is
// Pakistan-only (see docs/GOAL.md non-goals), so quiet hours can be evaluated
// against a fixed offset. Storing a per-user timezone would be the honest fix the
// day this ships anywhere else.
const PKT_OFFSET_MINUTES = 5 * 60;

const DEFAULT_PREFS = { push_alerts: true, email_digest: true, sms_alerts: false };

/** Minutes past local midnight, from a TIME column like '22:00:00'. */
function minutesOfDay(time) {
  if (!time) return null;
  const [h, m] = String(time).split(':').map(Number);
  if (!Number.isFinite(h) || !Number.isFinite(m)) return null;
  return h * 60 + m;
}

/**
 * Quiet hours wrap around midnight far more often than not (22:00 to 06:00), so
 * "start < now < end" is wrong for the common case. When start > end the window
 * spans midnight and the test inverts.
 */
function inQuietHours(prefs, now = new Date()) {
  const start = minutesOfDay(prefs.quiet_hours_start);
  const end = minutesOfDay(prefs.quiet_hours_end);
  if (start === null || end === null || start === end) return false;

  const local = (now.getUTCHours() * 60 + now.getUTCMinutes() + PKT_OFFSET_MINUTES) % (24 * 60);
  return start < end
    ? local >= start && local < end
    : local >= start || local < end;
}

/**
 * Which channels should carry this notification right now.
 * Exported for the tests and for the future push adapter to reuse verbatim.
 */
function resolveChannels(type, prefs, now = new Date()) {
  const severity = TYPES[type]?.severity || 'routine';
  const quiet = severity !== 'urgent' && inQuietHours(prefs, now);
  return {
    inApp: true, // always: the feed is the record
    push:  Boolean(prefs.push_alerts) && !quiet,
    email: Boolean(prefs.email_digest) && !quiet,
    sms:   Boolean(prefs.sms_alerts) && !quiet,
  };
}

/**
 * Record a notification and work out how it should be delivered.
 *
 * Never throws into the caller's path: a failed notification must not roll back
 * the action that caused it. An approved expense stays approved even if telling
 * the manager fails.
 *
 * @returns {Promise<{notification: object|null, channels: object}|null>}
 */
async function notify(userId, type, { title, body, entityType, entityId } = {}) {
  if (!TYPES[type]) {
    // A typo in a type string would otherwise sit undetected until someone asked
    // why a notification never arrived.
    throw new Error(`Unknown notification type "${type}". Add it to TYPES in notification.service.js.`);
  }
  if (!userId || !title) throw new Error('notify() needs a userId and a title');

  try {
    const prefs = (await usersRepo.getNotificationPrefs(userId)) || DEFAULT_PREFS;
    const channels = resolveChannels(type, prefs);
    const notification = await repo.insert({ userId, type, title, body, entityType, entityId });

    // Push goes out in the background: approving an expense must not wait on
    // Google, and a failed push must not undo it. `channels` is the decision for
    // every channel; email is the evening digest (jobs/digest.jobs.js).
    if (channels.push && pushProvider.isConfigured()) {
      track(deliverPush(userId, type, notification));
    }
    // SMS is for critical alerts only — the switch says so, and every text costs.
    // The admin's SMS switch (system settings) stops every text at once.
    if (channels.sms && TYPES[type]?.severity === 'urgent'
        && await require('../settings/settings.service').get('sms_alerts_enabled')) {
      track(deliverSms(userId, notification));
    }
    return { notification, channels };
  } catch (err) {
    console.error('[notify] failed', { userId, type, message: err.message });
    return null;
  }
}

// ---------------------------------------------------------------------------
// Push delivery
// ---------------------------------------------------------------------------

/** Deliveries still in flight — awaited by pendingPush() in tests and on shutdown. */
const inFlight = new Set();

function track(promise) {
  inFlight.add(promise);
  promise.finally(() => inFlight.delete(promise));
}

/** Resolves once every push started so far has finished. */
async function pendingPush() {
  await Promise.all([...inFlight]);
}

/**
 * The FCM message for one notification. Exported for the tests: what a phone
 * shows is decided here.
 *
 *  - `notification` is what Android/iOS draw in the tray when the app is closed.
 *  - `data` is what the app reads when the notification is tapped, to open the
 *    right screen. FCM data values must be strings.
 *  - Urgent types (weather, crop anomaly, overdue escalation…) go on the
 *    high-importance channel with high priority, so they make a sound and wake
 *    a sleeping phone; routine ones go on the quieter channel.
 *  - The iOS badge is the unread count, so the icon matches the in-app badge.
 */
function buildMessage(type, notification, unreadCount) {
  const urgent = TYPES[type]?.severity === 'urgent';
  return {
    notification: { title: notification.title, body: notification.body || undefined },
    data: {
      notificationId: String(notification.id),
      type,
      entityType: notification.entity_type ? String(notification.entity_type) : '',
      entityId: notification.entity_id ? String(notification.entity_id) : '',
    },
    android: {
      priority: urgent ? 'high' : 'normal',
      notification: {
        channelId: urgent ? 'urgent' : 'general',
        icon: 'ic_stat_cropsify',
        color: '#16281E',
        tag: String(notification.id),
      },
    },
    apns: {
      headers: { 'apns-priority': urgent ? '10' : '5' },
      payload: { aps: { sound: 'default', badge: unreadCount } },
    },
  };
}

async function deliverPush(userId, type, notification) {
  try {
    const tokens = await repo.tokensFor(userId);
    if (!tokens.length) return;

    const unread = await repo.countUnread(userId);
    const { sent, deadTokens } = await pushProvider.send(tokens, buildMessage(type, notification, unread));
    if (deadTokens.length) await repo.removeTokens(deadTokens);
    if (sent > 0) await repo.markPushed(notification.id);
  } catch (err) {
    console.error('[push] delivery failed', { userId, type, message: err.message });
  }
}

// ---------------------------------------------------------------------------
// SMS delivery — written, switched off until a gateway is paid for
// ---------------------------------------------------------------------------

/**
 * Text a critical alert to the user's phone.
 *
 * Without a gateway account (sms.provider isConfigured() false) nothing is
 * sent: the decision and the exact text are logged instead, so the path can be
 * shown working end to end. No phone, or not a Pakistani mobile → skipped.
 */
async function deliverSms(userId, notification) {
  try {
    const to = smsProvider.toE164(await repo.phoneOf(userId));
    if (!to) return;
    const text = smsProvider.formatSms(notification.title, notification.body);

    if (!smsProvider.isConfigured()) {
      console.log(`[sms] gateway not configured — would text ${to}: "${text}"`);
      return;
    }
    await smsProvider.send(to, text);
  } catch (err) {
    console.error('[sms] delivery failed', { userId, message: err.message });
  }
}

/**
 * Which delivery channels this server can actually use — shown beside the
 * switches, so a user is not left wondering why an enabled SMS never arrives.
 */
async function availableChannels(userId) {
  return {
    push: pushProvider.isConfigured(),
    email: Boolean(process.env.SMTP_HOST),
    sms: smsProvider.isConfigured(),
    phone: Boolean(smsProvider.toE164(await repo.phoneOf(userId))),
  };
}

// ---------------------------------------------------------------------------
// Daily email summary
// ---------------------------------------------------------------------------

/** The families a summary groups notifications into, in display order. */
const DIGEST_FAMILIES = [
  { label: 'alerts', match: (t) => ['weather_alert', 'satellite_anomaly', 'disease_detected',
    'security_alert', 'task_escalated'].includes(t) },
  { label: 'task updates', match: (t) => t.startsWith('task_') },
  { label: 'money updates', match: (t) => t.startsWith('expense_') || t === 'budget_threshold' },
  { label: 'messages', match: (t) => t === 'message_received' },
  { label: 'other updates', match: () => true },
];

/** How many items the email lists before "…and N more in the app". */
const DIGEST_MAX_ITEMS = 15;

/**
 * What a user's summary would say, or null when there is nothing to say.
 * Covers what arrived since their last summary, and never more than a day —
 * "your farm today", not a backlog.
 */
async function composeDigest(user, { now = new Date() } = {}) {
  const dayAgo = new Date(now.getTime() - 24 * 60 * 60 * 1000);
  const since = user.last_sent_at && new Date(user.last_sent_at) > dayAgo
    ? new Date(user.last_sent_at) : dayAgo;

  const items = await repo.notificationsSince(user.id, since);
  if (!items.length) return null;

  const counts = new Map();
  for (const n of items) {
    const family = DIGEST_FAMILIES.find((f) => f.match(n.type));
    counts.set(family.label, (counts.get(family.label) || 0) + 1);
  }
  return {
    name: user.full_name,
    groups: DIGEST_FAMILIES.filter((f) => counts.has(f.label))
      .map((f) => ({ label: f.label, count: counts.get(f.label) })),
    items: items.slice(0, DIGEST_MAX_ITEMS),
    total: items.length,
    unread: await repo.countUnread(user.id),
  };
}

/** A phone signs in or refreshes its FCM token, under the sign-in (`sessionId`) it belongs to. */
function registerDevice(userId, { token, platform, sessionId = null }) {
  return repo.upsertDevice({ token, userId, platform, sessionId });
}

/** Logged-out phones: no more push notifications. */
function removeDevicesForSessions(sessionIds) {
  return repo.removeDevicesForSessions(sessionIds);
}

function removeDevicesForUser(userId) {
  return repo.removeDevicesForUser(userId);
}

/** Sign-out: this phone stops receiving this user's notifications. */
async function unregisterDevice(userId, token) {
  await repo.removeDevice(token, userId);
}

/** Fan out one event to several people. Independent: one failure does not stop the rest. */
async function notifyMany(userIds, type, payload) {
  const unique = [...new Set(userIds.filter(Boolean))];
  return Promise.all(unique.map((id) => notify(id, type, payload)));
}

async function list(userId, { unreadOnly, limit, offset } = {}) {
  const [items, unreadCount] = await Promise.all([
    repo.findByUser(userId, { unreadOnly, limit, offset }),
    repo.countUnread(userId),
  ]);
  return { items, unreadCount };
}

function unreadCount(userId) {
  return repo.countUnread(userId);
}

async function markRead(id, userId) {
  const row = await repo.markRead(id, userId);
  // Someone else's notification is "not found", never "forbidden" — a 403 would
  // confirm the id exists.
  if (!row) throw Object.assign(new Error('Notification not found'), { statusCode: 404 });
  return row;
}

function markAllRead(userId) {
  return repo.markAllRead(userId);
}

module.exports = {
  notify,
  notifyMany,
  list,
  unreadCount,
  markRead,
  markAllRead,
  registerDevice,
  unregisterDevice,
  removeDevicesForSessions,
  removeDevicesForUser,
  availableChannels,
  composeDigest,
  DIGEST_FAMILIES,
  buildMessage,
  pendingPush,
  resolveChannels,
  inQuietHours,
  TYPES,
};
