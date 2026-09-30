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
  task_overdue:         { severity: 'routine' },
  task_escalated:       { severity: 'urgent'  },
  manager_assigned:     { severity: 'routine' },
  manager_invited:      { severity: 'routine' },
  // Phase 3 — money
  expense_submitted:    { severity: 'routine' },
  expense_approved:     { severity: 'routine' },
  expense_rejected:     { severity: 'routine' },
  budget_threshold:     { severity: 'urgent'  },
  // Phase 5-8 — the rest
  message_received:     { severity: 'routine' },
  calendar_activity_due:{ severity: 'routine' },
  calendar_rescheduled: { severity: 'routine' },
  weather_alert:        { severity: 'urgent'  },
  satellite_anomaly:    { severity: 'urgent'  },
  disease_detected:     { severity: 'urgent'  },
  daily_briefing:       { severity: 'routine' },
  security_alert:       { severity: 'urgent'  },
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
    // Push/email/SMS adapters hook in here once they exist; `channels` is the decision.
    return { notification, channels };
  } catch (err) {
    console.error('[notify] failed', { userId, type, message: err.message });
    return null;
  }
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
  resolveChannels,
  inQuietHours,
  TYPES,
};
