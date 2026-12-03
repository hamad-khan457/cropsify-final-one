const path = require('path');
const repo = require('./attachment.repository');
const storage = require('./attachment.storage');

/**
 * The display name, reduced to a bare filename.
 *
 * Nothing builds a path from this — storage.save() names files itself — but it is
 * echoed back in a Content-Disposition header, and storing `../../etc/passwd` as
 * a "name" invites the first person who does use it to build a path. Strip the
 * directory here so the stored value is what it claims to be.
 */
function displayName(original) {
  if (!original) return null;
  return path.basename(String(original).replace(/\\/g, '/')).slice(0, 255) || null;
}

/**
 * Store an upload.
 *
 * The bytes are written first, then the row. If the insert fails the file is
 * removed again, so the uploads directory never accumulates orphans that no row
 * points at and nothing will ever clean up.
 */
async function upload(userId, file, { kind, clientLat, clientLng, clientCapturedAt }) {
  if (!file || !file.buffer || !file.buffer.length) {
    throw storage.uploadError('A file is required.');
  }

  const mimeType = storage.detectMimeType(file.buffer, file.mimetype, kind);
  const storagePath = await storage.save(file.buffer, { kind, mimeType });

  try {
    return await repo.insert({
      uploadedBy: userId,
      kind,
      mimeType,
      sizeBytes: file.buffer.length,
      storagePath,
      originalName: displayName(file.originalname),
      clientLat,
      clientLng,
      clientCapturedAt,
    });
  } catch (err) {
    await storage.remove(storagePath);
    throw err;
  }
}

/**
 * Fetch an attachment the caller is allowed to see.
 *
 * Today that means the uploader. Later phases widen it: a landowner must be able
 * to open a receipt their manager uploaded, and a manager must see a worker's
 * proof photo. That check belongs here — one place, driven by `kind` and the row
 * the attachment is linked from.
 *
 * PHASE 2/3 HOOK: when tasks and expenses exist, extend this to also allow anyone
 * with access to the linked entity. Do not scatter the rule into those modules.
 *
 * Anything the caller may not see is 404, never 403: a 403 confirms the id exists.
 */
async function getForUser(id, userId) {
  const attachment = await repo.findById(id);
  const notFound = () => Object.assign(new Error('Attachment not found'), { statusCode: 404 });
  if (!attachment) throw notFound();
  if (attachment.uploaded_by === userId) return attachment;

  // A voice message is heard by the other person in the conversation. The
  // messages module decides who that is (still in the thread, still on the
  // parcel); required lazily because messages also reads attachments.
  if (attachment.kind === 'voice_message'
      && await require('../messages/message.service').canHearVoice(userId, id)) {
    return attachment;
  }
  // A photo on a support request is seen by the Cropsify team as well as the
  // person who sent it. The support module decides; required lazily for the
  // same reason as messages.
  if (attachment.kind === 'support_photo'
      && await require('../support/support.service').canSeePhoto(userId, id)) {
    return attachment;
  }
  // A profile picture is seen by anyone shown its owner, while it is in use and
  // a moderator has not hidden it.
  if (attachment.kind === 'profile_photo' && !attachment.hidden_at
      && await require('../users/users.service').canSeeProfilePhoto(id)) {
    return attachment;
  }
  // Task proof is what the landowner judges the work by, so anyone who can open
  // the task can see its photos. The tasks module decides; required lazily for
  // the same reason as messages.
  if (attachment.kind === 'task_proof'
      && await require('../tasks/task.service').canSeeProof(userId, id)) {
    return attachment;
  }
  // An expense receipt is the proof behind a claim the landowner approves or
  // rejects, so anyone who can read the expense's parcel can see it.
  if (attachment.kind === 'expense_receipt'
      && await require('../finance/finance.service').canSeeReceipt(userId, id)) {
    return attachment;
  }
  // A salary receipt is seen by the manager it was paid to as well as the
  // landowner who uploaded it.
  if (attachment.kind === 'salary_receipt'
      && await require('../managers/manager.pay.service').managerCanSeeReceipt(userId, id)) {
    return attachment;
  }
  // A payout slip — an admin's proof of a payment made by hand — is seen by the
  // landowner and the manager of that payment.
  if (attachment.kind === 'payout_slip'
      && await require('../payouts/payouts.admin.service').slipVisibleTo(id, userId)) {
    return attachment;
  }
  // An admin reviewing a report sees the reported photo or recording, hidden or not.
  if (['profile_photo', 'voice_message'].includes(attachment.kind)
      && await require('../moderation/moderation.service').adminCanReview(userId, id)) {
    return attachment;
  }
  // A treatment follow-up photo is part of the parcel's disease record, so anyone
  // who can read that parcel can see it. The scan module decides.
  if (attachment.kind === 'treatment_photo'
      && await require('../scan/scan.service').canSeeTreatmentPhoto(userId, id)) {
    return attachment;
  }
  throw notFound();
}

/** The row and a stream of its bytes, from whichever storage driver holds them. */
async function openFileForUser(id, userId) {
  const attachment = await getForUser(id, userId);
  const { stream, size } = await storage.open(attachment.storage_path);
  return { attachment, stream, size };
}

/** Row first, then bytes — a deleted row with a stray file beats a missing file with a live row. */
async function remove(id, userId) {
  const deleted = await repo.deleteById(id, userId);
  if (!deleted) throw Object.assign(new Error('Attachment not found'), { statusCode: 404 });
  await storage.remove(deleted.storage_path);
  return deleted.id;
}

module.exports = { upload, getForUser, openFileForUser, remove };
