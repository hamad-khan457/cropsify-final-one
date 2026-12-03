const repo = require('./users.repository');
const authRepo = require('../auth/auth.repository');
const attachmentService = require('../attachments/attachment.service');
const mailer = require('../../utils/email.utils');
const { hashPassword, comparePassword } = require('../../utils/hash.utils');
const { generateOtp, otpExpiresAt } = require('../../utils/otp.utils');

/** Wrong guesses allowed on one email-change code before it is thrown away. */
const MAX_EMAIL_CHANGE_ATTEMPTS = parseInt(process.env.OTP_MAX_ATTEMPTS || '3', 10);

/** A 4xx naming the field it belongs to, in the shape the app reads. */
const fieldError = (statusCode, field, message, details) =>
  Object.assign(new Error(message), { statusCode, errors: [{ field, message }], details });

/** The account, with the given password checked against it. */
async function checkPassword(userId, password, field = 'password', message = 'Password is incorrect') {
  const account = await repo.findCredentials(userId);
  if (!account) throw Object.assign(new Error('User not found'), { statusCode: 404 });
  if (!(await comparePassword(password, account.password_hash))) throw fieldError(400, field, message);
  return account;
}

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
  await checkPassword(userId, currentPassword, 'currentPassword', 'Current password is incorrect');
  if (currentPassword === newPassword) {
    throw fieldError(422, 'newPassword', 'Choose a password different from your current one');
  }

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
  await checkPassword(userId, password, 'password', 'Password confirmation failed');

  await repo.deactivateUser(userId);
  await authRepo.revokeAllUserTokens(userId);

  return { message: 'Account deactivated successfully' };
}

// ─── Profile picture ──────────────────────────────────────────────────────────

/** Strip the bookkeeping column so the reply is the plain profile. */
function withoutPrevious({ previous_photo_id: _ignored, ...profile }) {
  return profile;
}

/**
 * Use an uploaded file as the profile picture. It must be one this user
 * uploaded as a profile_photo; anything else is 404, the same as a file that
 * does not exist. The picture it replaces is deleted, file and row, so old
 * photos do not pile up in storage.
 */
async function setPhoto(userId, attachmentId) {
  let attachment;
  try {
    attachment = await attachmentService.getForUser(attachmentId, userId);
  } catch (err) {
    if (err.statusCode === 404) throw fieldError(404, 'attachmentId', 'Photo not found');
    throw err;
  }
  if (attachment.kind !== 'profile_photo' || attachment.uploaded_by !== userId) {
    throw fieldError(404, 'attachmentId', 'Photo not found');
  }

  const updated = await repo.setPhoto(userId, attachmentId);
  if (!updated) throw Object.assign(new Error('User not found'), { statusCode: 404 });
  await removeOldPhoto(updated.previous_photo_id, attachmentId, userId);
  return withoutPrevious(updated);
}

async function removePhoto(userId) {
  const updated = await repo.setPhoto(userId, null);
  if (!updated) throw Object.assign(new Error('User not found'), { statusCode: 404 });
  await removeOldPhoto(updated.previous_photo_id, null, userId);
  return withoutPrevious(updated);
}

/** Best effort: the account already points elsewhere, so a leftover file is only clutter. */
async function removeOldPhoto(previousId, currentId, userId) {
  if (!previousId || previousId === currentId) return;
  try {
    await attachmentService.remove(previousId, userId);
  } catch (err) {
    console.error('[users] old profile photo not removed:', err.message);
  }
}

/**
 * A profile picture is shown wherever its owner's name is: a landowner browsing
 * managers to hire, a manager's worker list, a message thread. So any signed-in
 * user may see one, but only while it is the current picture of an active
 * account. A replaced, removed or never-used upload stays its uploader's alone.
 * The id itself only reaches someone in a response that already shows its owner.
 */
function canSeeProfilePhoto(attachmentId) {
  return repo.isProfilePhotoInUse(attachmentId);
}

// ─── Email change ─────────────────────────────────────────────────────────────

/**
 * Step one: check the password, check nobody else has the address, and mail a
 * code to it. The account keeps its current email until the code comes back.
 */
async function requestEmailChange(userId, { newEmail, password }) {
  const account = await checkPassword(userId, password);

  if (account.email.toLowerCase() === newEmail.toLowerCase()) {
    throw fieldError(422, 'newEmail', 'That is already your email');
  }
  if (await repo.emailTakenByOther(newEmail, userId)) {
    throw fieldError(409, 'newEmail', 'Another account already uses this email');
  }

  const otpCode = generateOtp();
  const expiresAt = otpExpiresAt();
  await repo.upsertEmailChange(userId, { newEmail, otpCode, expiresAt });
  try {
    await mailer.sendEmailChangeOtpEmail(newEmail, otpCode, account.full_name);
  } catch (err) {
    await repo.deleteEmailChange(userId);
    console.error('[users] email-change code not sent:', err.message);
    throw Object.assign(new Error('Could not send the code to that address. Try again shortly.'),
      { statusCode: 503, expose: true });
  }
  return { newEmail, expiresAt };
}

/** Step two: the code from the new inbox. Right code -> the account moves there. */
async function confirmEmailChange(userId, otp) {
  const pending = await repo.findEmailChange(userId);
  if (!pending || pending.expired) {
    if (pending) await repo.deleteEmailChange(userId);
    throw fieldError(400, 'otp', 'This code has expired. Ask for a new one.', { code: 'OTP_EXPIRED' });
  }

  if (pending.otp_code !== otp) {
    const attempts = await repo.incrementEmailChangeAttempts(userId);
    if (attempts >= MAX_EMAIL_CHANGE_ATTEMPTS) {
      await repo.deleteEmailChange(userId);
      throw fieldError(429, 'otp', 'Too many incorrect attempts. Ask for a new code.',
        { code: 'OTP_ATTEMPTS_EXCEEDED' });
    }
    throw fieldError(400, 'otp', 'Incorrect code');
  }

  // Checked again: the address may have been taken while the code was in transit.
  if (await repo.emailTakenByOther(pending.new_email, userId)) {
    await repo.deleteEmailChange(userId);
    throw fieldError(409, 'newEmail', 'Another account already uses this email');
  }

  const account = await repo.findCredentials(userId);
  const updated = await repo.applyEmailChange(userId, pending.new_email);
  if (!updated) throw Object.assign(new Error('User not found'), { statusCode: 404 });

  // The old inbox hears about it, so a change the owner did not make is noticed.
  mailer.sendEmailChangedNotice(account.email, updated.email, account.full_name)
    .catch((err) => console.error('[users] email-changed notice not sent:', err.message));

  return updated;
}

async function exportData(userId) {
  const data = await repo.exportUserData(userId);
  if (!data) throw Object.assign(new Error('User not found'), { statusCode: 404 });
  return data;
}

module.exports = {
  checkPassword,
  getProfile,
  updateProfile,
  changePassword,
  setPhoto,
  removePhoto,
  canSeeProfilePhoto,
  requestEmailChange,
  confirmEmailChange,
  updateNotificationPrefs,
  getNotificationPrefs,
  notificationChannels,
  deactivateAccount,
  exportData,
};