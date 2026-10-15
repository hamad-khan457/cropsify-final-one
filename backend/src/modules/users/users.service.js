const repo = require('./users.repository');
const authRepo = require('../auth/auth.repository');
const { hashPassword, comparePassword } = require('../../utils/hash.utils');

async function getProfile(userId) {
  const profile = await repo.getProfile(userId);
  if (!profile) throw Object.assign(new Error('User not found'), { statusCode: 404 });
  return profile;
}

async function updateProfile(userId, updates) {
  const updated = await repo.updateProfile(userId, updates);
  if (!updated) throw Object.assign(new Error('User not found'), { statusCode: 404 });
  return updated;
}

async function changePassword(userId, currentPassword, newPassword) {
  const { rows } = await require('../../config/database').query(
    'SELECT password_hash FROM users WHERE id = $1',
    [userId],
  );
  if (!rows[0]) throw Object.assign(new Error('User not found'), { statusCode: 404 });

  const valid = await comparePassword(currentPassword, rows[0].password_hash);
  if (!valid) throw Object.assign(new Error('Current password is incorrect'), { statusCode: 400 });

  const newHash = await hashPassword(newPassword);
  await authRepo.updatePassword(userId, newHash);

  return { message: 'Password changed successfully' };
}

/**
 * Change the fields that were sent and keep the rest. The repository writes
 * every column, so a settings screen flipping one switch used to null out the
 * others — a 500 on the NOT NULL booleans. An explicit `null` still clears the
 * quiet hours; a field that is absent is left alone.
 */
async function updateNotificationPrefs(userId, prefs) {
  const current = await repo.getNotificationPrefs(userId);
  const pick = (key, column, fallback) =>
    (prefs[key] !== undefined ? prefs[key] : (current ? current[column] : fallback));
  return repo.upsertNotificationPrefs(userId, {
    pushAlerts:      pick('pushAlerts', 'push_alerts', true),
    emailDigest:     pick('emailDigest', 'email_digest', true),
    smsAlerts:       pick('smsAlerts', 'sms_alerts', false),
    quietHoursStart: pick('quietHoursStart', 'quiet_hours_start', null),
    quietHoursEnd:   pick('quietHoursEnd', 'quiet_hours_end', null),
  });
}

async function getNotificationPrefs(userId) {
  return repo.getNotificationPrefs(userId);
}

/**
 * Which channels the server can deliver on right now, beside the switches
 * (push needs Firebase, SMS a paid gateway, SMS also a phone number).
 * Required lazily: the notification module reads this module's repository.
 */
function notificationChannels(userId) {
  return require('../notifications/notification.service').availableChannels(userId);
}

async function deactivateAccount(userId, password) {
  const { rows } = await require('../../config/database').query(
    'SELECT password_hash FROM users WHERE id = $1',
    [userId],
  );
  if (!rows[0]) throw Object.assign(new Error('User not found'), { statusCode: 404 });

  const valid = await comparePassword(password, rows[0].password_hash);
  if (!valid) throw Object.assign(new Error('Password confirmation failed'), { statusCode: 400 });

  await repo.deactivateUser(userId);
  await authRepo.revokeAllUserTokens(userId);

  return { message: 'Account deactivated successfully' };
}

async function exportData(userId) {
  const data = await repo.exportUserData(userId);
  if (!data) throw Object.assign(new Error('User not found'), { statusCode: 404 });
  return data;
}

module.exports = {
  getProfile,
  updateProfile,
  changePassword,
  updateNotificationPrefs,
  getNotificationPrefs,
  notificationChannels,
  deactivateAccount,
  exportData,
};