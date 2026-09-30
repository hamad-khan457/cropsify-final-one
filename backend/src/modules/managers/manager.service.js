const crypto = require('crypto');
const repo = require('./manager.repository');
const { query } = require('../../config/database');
const { assertParcelAccess } = require('../parcels/parcel.access');
const notifications = require('../notifications/notification.service');
const { sendManagerInviteEmail } = require('../../utils/email.utils');

const INVITE_TTL_DAYS = 7;

/**
 * How a manager's performance score is composed (FR4.5).
 *
 * Declared here as data rather than scattered through the calculation, because
 * the weights are a product decision someone will want to read and argue with.
 * They must sum to 1.
 *
 * Two components have no source yet: tasks and expenses do not exist until
 * Phases 2 and 3. Rather than invent numbers, the score is computed over the
 * components that *can* be measured and reports which ones those were — a score
 * of 87 built from one input is not the same claim as 87 built from four, and
 * the caller is told which it is holding.
 */
const SCORE_WEIGHTS = {
  taskCompletion: 0.40,  // Phase 2
  timeliness:     0.25,  // Phase 2
  expenseAccuracy:0.15,  // Phase 3
  manualRating:   0.20,  // available now
};

function notFound(what = 'Manager') {
  return Object.assign(new Error(`${what} not found`), { statusCode: 404 });
}

function badRequest(message, field) {
  const err = new Error(message);
  err.statusCode = 422;
  if (field) err.errors = [{ field, message }];
  return err;
}

/** A user row, only if it is a live verified manager. */
async function requireManagerUser(managerId) {
  const { rows } = await query(
    `SELECT id, full_name, email, role, is_active, is_verified FROM users WHERE id = $1`,
    [managerId],
  );
  const user = rows[0];
  if (!user || user.role !== 'manager' || !user.is_active) throw notFound();
  return user;
}

// ---------------------------------------------------------------------------
// Profiles
// ---------------------------------------------------------------------------

async function getProfile(managerId) {
  const profile = await repo.getProfile(managerId);
  if (!profile) throw notFound();
  const rating = await repo.ratingSummary(managerId);
  return { ...profile, avg_rating: rating.avgStars, rating_count: rating.count };
}

function updateMyProfile(userId, body) {
  return repo.upsertProfile(userId, body);
}

function search(filters) {
  return repo.search(filters);
}

// ---------------------------------------------------------------------------
// Assignments
// ---------------------------------------------------------------------------

/**
 * Give a manager access to a parcel. Landowner only — a manager with 'full'
 * permission still must not be able to bring in another manager, which is why
 * this asks for 'owner' rather than 'manage'.
 */
async function assignManager(userId, { parcelId, managerId, permissionLevel,
                                       maxExpenseAmount, canCreateTasks }) {
  await assertParcelAccess(userId, parcelId, 'owner');
  const manager = await requireManagerUser(managerId);

  if (await repo.findAssignment(parcelId, managerId)) {
    throw Object.assign(
      new Error('That manager is already assigned to this parcel'),
      { statusCode: 409 },
    );
  }

  const assignment = await repo.assign({
    parcelId, managerId, assignedBy: userId, permissionLevel, maxExpenseAmount, canCreateTasks,
  });

  const { rows } = await query('SELECT name FROM parcels WHERE id = $1', [parcelId]);
  await notifications.notify(managerId, 'manager_assigned', {
    title: `You now manage ${rows[0]?.name || 'a parcel'}`,
    body: `Access level: ${assignment.permission_level.replace('_', ' ')}`,
    entityType: 'parcel',
    entityId: parcelId,
  });

  return { ...assignment, manager_name: manager.full_name };
}

async function updateAssignment(userId, assignmentId, changes) {
  const existing = await repo.findAssignmentById(assignmentId);
  if (!existing || !existing.is_active) throw notFound('Assignment');
  await assertParcelAccess(userId, existing.parcel_id, 'owner');

  const updated = await repo.updateAssignment(assignmentId, changes);
  if (!updated) throw notFound('Assignment');
  return updated;
}

async function revokeAssignment(userId, assignmentId) {
  const existing = await repo.findAssignmentById(assignmentId);
  if (!existing || !existing.is_active) throw notFound('Assignment');
  await assertParcelAccess(userId, existing.parcel_id, 'owner');

  const revoked = await repo.revokeAssignment(assignmentId);
  if (!revoked) throw notFound('Assignment');
  return revoked;
}

async function listAssignments(userId, parcelId) {
  // Read access is enough to see who else is on the parcel.
  await assertParcelAccess(userId, parcelId, 'read');
  return repo.listAssignmentsForParcel(parcelId);
}

function myParcels(managerId) {
  return repo.listParcelsForManager(managerId);
}

// ---------------------------------------------------------------------------
// Invitations
// ---------------------------------------------------------------------------

const hashToken = (token) => crypto.createHash('sha256').update(token).digest('hex');

/**
 * Invite someone who is not on the platform yet (FR4.4).
 *
 * The raw token is returned to the caller exactly once, for the email; only its
 * hash is stored, so a database leak cannot produce a working link. Same rule as
 * refresh tokens.
 */
async function invite(userId, { parcelId, email, phone, permissionLevel,
                                maxExpenseAmount, canCreateTasks }) {
  await assertParcelAccess(userId, parcelId, 'owner');
  if (!email && !phone) throw badRequest('An email address or phone number is required', 'email');

  // Someone already registered should be assigned, not invited — otherwise they
  // get a link that tells them to create an account they already have.
  if (email) {
    const { rows } = await query(
      `SELECT id, role FROM users WHERE lower(email) = lower($1) AND is_active`, [email],
    );
    if (rows[0]) {
      throw Object.assign(
        new Error(rows[0].role === 'manager'
          ? 'That manager is already on Cropsify — assign them directly instead.'
          : 'That email belongs to an account that is not a manager.'),
        { statusCode: 409 },
      );
    }
  }

  const token = crypto.randomBytes(32).toString('hex');
  const expiresAt = new Date(Date.now() + INVITE_TTL_DAYS * 24 * 60 * 60 * 1000);

  const invitation = await repo.createInvitation({
    landownerId: userId, parcelId, email, phone, tokenHash: hashToken(token),
    permissionLevel, maxExpenseAmount, canCreateTasks, expiresAt,
  });

  if (email) {
    const { rows } = await query('SELECT full_name FROM users WHERE id = $1', [userId]);
    const link = `${process.env.FRONTEND_URL || 'http://localhost:3000'}/invite/${token}`;

    // Deliberately not awaited. The invitation is already committed and the
    // token is already in the response, so the email is a convenience — and
    // awaiting it makes an unreachable SMTP server hang the request for as long
    // as nodemailer keeps retrying. The landowner gets their link either way and
    // can relay it themselves.
    sendManagerInviteEmail(email, link, rows[0]?.full_name || 'A landowner')
      .catch((err) => console.error('[managers] invite email failed', err.message));
  }

  // `token` is for the caller to relay (SMS, or showing the link). It is never
  // readable again after this response.
  return { invitation, token };
}

function listInvitations(userId) {
  return repo.listInvitations(userId);
}

async function revokeInvitation(userId, invitationId) {
  const revoked = await repo.revokeInvitation(invitationId, userId);
  if (!revoked) throw notFound('Invitation');
  return revoked;
}

/**
 * Redeem an invitation for the signed-in manager.
 *
 * Expiry and single-use are enforced inside the transaction, not here: two
 * requests arriving together must not both succeed.
 */
async function acceptInvitation(userId, token) {
  const invitation = await repo.findInvitationByTokenHash(hashToken(token));
  if (!invitation) throw notFound('Invitation');
  if (invitation.accepted_at || invitation.revoked_at || new Date(invitation.expires_at) <= new Date()) {
    throw badRequest('That invitation is no longer valid. Ask the landowner to send a new one.');
  }
  await requireManagerUser(userId);

  const assignment = await repo.acceptInvitation(invitation, userId);
  if (!assignment) throw badRequest('That invitation is no longer valid.');

  await notifications.notify(invitation.landowner_id, 'manager_assigned', {
    title: 'Your invited manager has joined',
    body: 'They now have access to the parcel you invited them to.',
    entityType: 'parcel',
    entityId: invitation.parcel_id,
  });
  return assignment;
}

/**
 * Called from the registration flow: a new manager automatically picks up every
 * live invitation sent to their address (FR4.4 — "automatically linked to the
 * landowner's parcel upon joining").
 *
 * Best effort. A failure here must not fail the registration that triggered it.
 */
async function claimInvitationsForNewManager(userId, email) {
  if (!email) return [];
  try {
    const open = await repo.findOpenInvitationsForEmail(email);
    const claimed = [];
    for (const invitation of open) {
      const assignment = await repo.acceptInvitation(invitation, userId);
      if (assignment) {
        claimed.push(assignment);
        await notifications.notify(invitation.landowner_id, 'manager_assigned', {
          title: 'Your invited manager has joined',
          body: 'They now have access to the parcel you invited them to.',
          entityType: 'parcel',
          entityId: invitation.parcel_id,
        });
      }
    }
    return claimed;
  } catch (err) {
    console.error('[managers] claiming invitations failed', err.message);
    return [];
  }
}

// ---------------------------------------------------------------------------
// Ratings and performance
// ---------------------------------------------------------------------------

async function rate(userId, managerId, { parcelId, month, stars, note }) {
  await assertParcelAccess(userId, parcelId, 'owner');
  if (!await repo.findAssignment(parcelId, managerId)) {
    throw badRequest('That manager is not assigned to this parcel', 'managerId');
  }
  // Default to the current month; the repository normalises to its first day.
  return repo.upsertRating({
    managerId, landownerId: userId, parcelId,
    month: month || new Date().toISOString().slice(0, 10),
    stars, note,
  });
}

/**
 * The manager's scorecard (FR4.3, FR4.5).
 *
 * Only components with a real source contribute. The response says which ones
 * those were and which are still unavailable, so nobody reads a partial score as
 * a complete one.
 */
async function performance(userId, managerId, { parcelId } = {}) {
  if (parcelId) await assertParcelAccess(userId, parcelId, 'read');
  await requireManagerUser(managerId);

  // Required lazily: task.service reaches back into parcel.access, and a
  // top-level require here would close the loop at module load.
  const taskRepo = require('../tasks/task.repository');
  const financeRepo = require('../finance/finance.repository');

  const [rating, parcels, tasks, expenses] = await Promise.all([
    repo.ratingSummary(managerId, { parcelId }),
    repo.listParcelsForManager(managerId),
    taskRepo.managerStats(managerId, { parcelId }),
    financeRepo.managerExpenseStats(managerId, { parcelId }),
  ]);

  const components = {
    taskCompletion: tasks.total === 0
      ? { value: null, available: false, reason: 'no tasks assigned yet' }
      : { value: (tasks.approved / tasks.total) * 100, available: true,
          approved: tasks.approved, total: tasks.total },

    // Approved on or before the deadline, over everything that reached approval.
    // A manager with nothing approved yet is unmeasured, not punctual.
    timeliness: tasks.approved === 0
      ? { value: null, available: false, reason: 'nothing approved yet' }
      : { value: (tasks.on_time / tasks.approved) * 100, available: true,
          onTime: tasks.on_time, approved: tasks.approved, escalated: tasks.escalated },

    // Claims approved over claims reviewed. Pending ones are excluded: a manager
    // is not penalised for a landowner who has not got round to reviewing yet.
    expenseAccuracy: (expenses.approved + expenses.rejected) === 0
      ? { value: null, available: false, reason: 'no expenses reviewed yet' }
      : { value: (expenses.approved / (expenses.approved + expenses.rejected)) * 100,
          available: true, approved: expenses.approved, rejected: expenses.rejected,
          flagged: expenses.flagged },
    manualRating: rating.avgStars === null
      ? { value: null, available: false, reason: 'not rated yet' }
      // 1-5 stars onto 0-100, so every component shares one scale.
      : { value: ((rating.avgStars - 1) / 4) * 100, available: true, ratings: rating.count },
  };

  // Re-normalise over what is measurable: scoring the missing components as zero
  // would report a diligent manager as failing because the feature does not exist.
  const measured = Object.entries(components).filter(([, c]) => c.available);
  const totalWeight = measured.reduce((sum, [key]) => sum + SCORE_WEIGHTS[key], 0);
  const score = totalWeight === 0
    ? null
    : Math.round(measured.reduce((sum, [key, c]) => sum + c.value * SCORE_WEIGHTS[key], 0) / totalWeight);

  return {
    managerId,
    score,
    scoreBasis: {
      weights: SCORE_WEIGHTS,
      measuredComponents: measured.map(([key]) => key),
      coverage: Number(totalWeight.toFixed(2)),
    },
    components,
    assignedParcels: parcels.length,
    tasks,
    expenses,
    ratings: rating,
  };
}

function listRatings(managerId, options) {
  return repo.listRatings(managerId, options);
}

module.exports = {
  getProfile, updateMyProfile, search,
  assignManager, updateAssignment, revokeAssignment, listAssignments, myParcels,
  invite, listInvitations, revokeInvitation, acceptInvitation, claimInvitationsForNewManager,
  rate, listRatings, performance,
  SCORE_WEIGHTS, INVITE_TTL_DAYS,
};
