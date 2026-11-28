const crypto = require('crypto');
const repo = require('./manager.repository');
const pay = require('./manager.pay.service');
const { query } = require('../../config/database');
const { assertParcelAccess } = require('../parcels/parcel.access');
const notifications = require('../notifications/notification.service');
const finance = require('../finance/finance.service');
const billing = require('../billing/billing.service');
// The module, not a destructured function, so the tests can stand in for SMTP.
const mailer = require('../../utils/email.utils');

const INVITE_TTL_DAYS = 7;
/** How long an invitation waits for the mail server before giving up. */
const INVITE_EMAIL_TIMEOUT_MS = Number(process.env.INVITE_EMAIL_TIMEOUT_MS || 20000);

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

/**
 * A parcel has one manager at a time (a manager may run many parcels). The
 * error names who holds it, so the app can offer to replace them.
 */
function parcelTaken(held, managerId) {
  if (held.manager_id === managerId) {
    return Object.assign(new Error('That manager is already assigned to this parcel'),
      { statusCode: 409 });
  }
  return Object.assign(
    new Error(`${held.manager_name} already manages this parcel. A parcel has one manager — `
      + `replace ${held.manager_name}, or remove them first.`),
    {
      statusCode: 409,
      details: {
        code: 'PARCEL_HAS_MANAGER',
        currentManager: { id: held.manager_id, name: held.manager_name, assignmentId: held.id },
      },
    },
  );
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
/**
 * A manager has joined a parcel: start the season that was waiting for one.
 * Required lazily — plans reach back into managers through parcel access — and
 * it never throws, so the manager's access stands whatever happens to the plan.
 */
function startWaitingPlan(parcelId, managerId) {
  return require('../plans/plan.service').activateAwaitingPlan(parcelId, managerId);
}

/**
 * Give a parcel its manager. A parcel already managed by someone else is refused
 * unless `replace` is set, in which case the current manager's access is closed
 * in the same transaction — the parcel is never left with two, or with none.
 */
async function assignManager(userId, { parcelId, managerId, permissionLevel, maxExpenseAmount,
                                       canCreateTasks, budgetPkr, replace = false, monthlySalaryPkr }) {
  await assertParcelAccess(userId, parcelId, 'owner');
  const manager = await requireManagerUser(managerId);

  // Checked before anything is written; the repository checks again under a lock.
  const held = await repo.findActiveForParcel(parcelId);
  if (held && (held.manager_id === managerId || !replace)) throw parcelTaken(held, managerId);
  // A manager already on another of this owner's parcels is not a new one.
  await billing.assertWithinLimit(userId, 'managers', { managerId });

  // The budget the manager will be spending against, set as the parcel is handed
  // over. Only after every check above, so a refused assignment changes nothing.
  const budget = budgetPkr != null
    ? await finance.setParcelBudget(userId, parcelId, Number(budgetPkr))
    : null;

  const result = await repo.assign({
    parcelId, managerId, assignedBy: userId, permissionLevel, maxExpenseAmount, canCreateTasks, replace,
    // A manager still owed salary is paid before they are replaced.
    beforeReplace: (client, current) => pay.assertSettled(client, current),
    onCreated: (client, created) => pay.startSalary(client, created, { monthlySalaryPkr, setBy: userId }),
  });
  if (result.held) throw parcelTaken(result.held, managerId);   // lost a race
  const { assignment, replaced } = result;

  const { rows } = await query('SELECT name FROM parcels WHERE id = $1', [parcelId]);
  await notifications.notify(managerId, 'manager_assigned', {
    title: `You now manage ${rows[0]?.name || 'a parcel'}`,
    body: `Access level: ${assignment.permission_level.replace('_', ' ')}`,
    entityType: 'parcel',
    entityId: parcelId,
  });
  const started = await startWaitingPlan(parcelId, managerId);

  return { assignment: { ...assignment, manager_name: manager.full_name }, budget, replaced,
           planStarted: started ? { planId: started.plan.id, tasksCreated: started.tasksCreated }
             : null };
}

async function updateAssignment(userId, assignmentId, changes) {
  const existing = await repo.findAssignmentById(assignmentId);
  if (!existing || !existing.is_active) throw notFound('Assignment');
  await assertParcelAccess(userId, existing.parcel_id, 'owner');

  const updated = await repo.updateAssignment(assignmentId, changes);
  if (!updated) throw notFound('Assignment');
  return updated;
}

/** Remove a manager — refused with 409 UNPAID_SALARY while they are owed salary. */
async function revokeAssignment(userId, assignmentId) {
  const existing = await repo.findAssignmentById(assignmentId);
  if (!existing || !existing.is_active) throw notFound('Assignment');
  await assertParcelAccess(userId, existing.parcel_id, 'owner');

  const revoked = await pay.revokeIfSettled(userId, assignmentId);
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
                                maxExpenseAmount, canCreateTasks, budgetPkr, monthlySalaryPkr }) {
  await assertParcelAccess(userId, parcelId, 'owner');
  if (!email && !phone) throw badRequest('An email address or phone number is required', 'email');

  // An invitation is an offer of the parcel; one that already has its manager is
  // not on offer. Replacing someone with a newcomer starts with removing them.
  const held = await repo.findActiveForParcel(parcelId);
  if (held) {
    const err = parcelTaken(held, null);
    err.message = `${held.manager_name} already manages this parcel. A parcel has one manager — `
      + 'remove them before inviting someone new.';
    throw err;
  }

  // Someone already registered should be assigned, not invited — otherwise they
  // get a link that tells them to create an account they already have. The code
  // lets the app take the landowner to that manager in the managers list, which
  // finds them by the same email or phone, with the Assign button right there.
  const existing = await repo.findAccountByContact({ email, phone });
  if (existing) {
    const isManager = existing.role === 'manager';
    throw Object.assign(
      new Error(isManager
        ? 'That manager is already on Cropsify — assign them directly instead.'
        : `That ${existing.matched} belongs to an account that is not a manager.`),
      {
        statusCode: 409,
        details: isManager
          ? { code: 'MANAGER_EXISTS', contact: existing.matched === 'email' ? email : phone }
          : { code: 'ACCOUNT_NOT_MANAGER' },
      },
    );
  }
  await billing.assertWithinLimit(userId, 'managers');

  const token = crypto.randomBytes(32).toString('hex');
  const expiresAt = new Date(Date.now() + INVITE_TTL_DAYS * 24 * 60 * 60 * 1000);
  const link = invitationLink(token);

  const invitation = await repo.createInvitation({
    landownerId: userId, parcelId, email, phone, tokenHash: hashToken(token),
    permissionLevel, maxExpenseAmount, canCreateTasks, expiresAt, monthlySalaryPkr,
  });

  if (email) {
    const ctx = await repo.inviteContext(userId, parcelId);

    // Awaited, with a ceiling. The email is how the link reaches the manager —
    // the app no longer shows it — so "sent" must mean sent. If the mail server
    // refuses or does not answer in time, the invitation is withdrawn and the
    // landowner is told to try again, rather than believing a link went out
    // that never did.
    let timer;
    try {
      await Promise.race([
        mailer.sendManagerInviteEmail(email, {
          link,
          inviterName: ctx?.landowner_name || 'A landowner',
          parcelName: ctx?.parcel_name || 'their farm',
          validDays: INVITE_TTL_DAYS,
        }),
        new Promise((_, reject) => {
          timer = setTimeout(() => reject(new Error('mail server did not answer in time')),
            INVITE_EMAIL_TIMEOUT_MS);
        }),
      ]);
    } catch (err) {
      console.error('[managers] invite email failed', err.message);
      await repo.revokeInvitation(invitation.id, userId);
      throw Object.assign(
        new Error('The invitation email could not be sent. Check the address and try again.'),
        // 5xx messages are hidden unless marked as written for users; this one is.
        // (The error handler never sends codes on a 5xx, so the app shows the message.)
        { statusCode: 502, expose: true },
      );
    } finally {
      clearTimeout(timer);
    }
  }

  // Set only once the invitation has actually gone out: a withdrawn invitation
  // must not have changed the parcel's money.
  const budget = budgetPkr != null
    ? await finance.setParcelBudget(userId, parcelId, Number(budgetPkr))
    : null;

  // `token` is for the caller to relay (SMS, or showing the link). It is never
  // readable again after this response.
  //
  // `link` is returned as well as the token so the mobile client can display the
  // exact URL that was emailed. The client has no way to know FRONTEND_URL, and
  // rebuilding it there would drift from this the first time the web app moves.
  return { invitation, token, link, budget };
}

/**
 * The link in the invitation email: a page this API serves itself
 * (GET /invite/:token). PUBLIC_URL is the API's address as the invited person's
 * phone can reach it — the PC's LAN address while testing, the real domain once
 * deployed. It used to point at the admin web app, which has no invite page.
 */
function invitationLink(token) {
  const base = (process.env.PUBLIC_URL || 'http://localhost:5000').replace(/\/+$/, '');
  return `${base}/invite/${token}`;
}

/**
 * What the public invitation page shows. Never throws for a bad token: the
 * page has to say something useful to whoever tapped the link.
 *
 * @returns {{state: 'valid'|'accepted'|'revoked'|'expired'|'not_found', ...}}
 */
async function invitationPage(token, now = new Date()) {
  if (!/^[0-9a-f]{64}$/i.test(String(token || ''))) return { state: 'not_found' };
  const inv = await repo.invitationPreview(hashToken(token));
  if (!inv) return { state: 'not_found' };

  const details = {
    landownerName: inv.landowner_name,
    parcelName: inv.parcel_name,
    email: inv.email,
    expiresAt: inv.expires_at,
  };
  if (inv.accepted_at) return { state: 'accepted', ...details };
  if (inv.revoked_at) return { state: 'revoked', ...details };
  if (new Date(inv.expires_at) <= now) return { state: 'expired', ...details };

  // Only an open invitation shows the land itself: where it is, its shape and
  // the money that comes with it. The token is the credential, as for the page.
  const budget = await finance.liveBudget(inv.parcel_id);
  return {
    state: 'valid',
    ...details,
    parcel: {
      location: inv.parcel_location,
      areaAcres: inv.area_acres != null ? Number(inv.area_acres) : null,
      boundary: inv.boundary_geojson ? JSON.parse(inv.boundary_geojson) : null,
      centroid: inv.centroid_lat != null
        ? { lat: Number(inv.centroid_lat), lng: Number(inv.centroid_lng) }
        : null,
    },
    budget: budget ? { amountPkr: Number(budget.amount_pkr), season: budget.season } : null,
  };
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

  const result = await repo.acceptInvitation(invitation, userId, { onCreated: salaryFrom(invitation) });
  if (!result) throw badRequest('That invitation is no longer valid.');
  if (result.held) {
    const err = parcelTaken(result.held, userId);
    err.message = 'This parcel has been given to another manager since you were invited. '
      + 'Ask the landowner to send a new invitation if they still want you.';
    throw err;
  }
  const { assignment } = result;

  await notifications.notify(invitation.landowner_id, 'manager_assigned', {
    title: 'Your invited manager has joined',
    body: 'They now have access to the parcel you invited them to.',
    entityType: 'parcel',
    entityId: invitation.parcel_id,
  });
  await startWaitingPlan(invitation.parcel_id, userId);
  return assignment;
}

/** The salary an accepted invitation starts the assignment on: the one offered, or the scale's. */
function salaryFrom(invitation) {
  return (client, created) => pay.startSalary(client, created, {
    monthlySalaryPkr: invitation.monthly_salary_pkr, setBy: invitation.landowner_id,
    reason: 'Offered in the invitation',
  });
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
      // A parcel that found its manager meanwhile is skipped, not fatal: the
      // other invitations still deserve to be claimed.
      const result = await repo.acceptInvitation(invitation, userId,
        { onCreated: salaryFrom(invitation) });
      if (result?.assignment) {
        claimed.push(result.assignment);
        await notifications.notify(invitation.landowner_id, 'manager_assigned', {
          title: 'Your invited manager has joined',
          body: 'They now have access to the parcel you invited them to.',
          entityType: 'parcel',
          entityId: invitation.parcel_id,
        });
        await startWaitingPlan(invitation.parcel_id, userId);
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
  const rating = await repo.upsertRating({
    managerId, landownerId: userId, parcelId,
    month: month || new Date().toISOString().slice(0, 10),
    stars, note,
  });
  if (rating.note) {
    await require('../moderation/moderation.service').screen({
      entityType: 'manager_rating', entityId: rating.id, ownerId: userId, text: rating.note,
    });
  }
  return rating;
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
  invite, invitationLink, invitationPage,
  listInvitations, revokeInvitation, acceptInvitation, claimInvitationsForNewManager,
  rate, listRatings, performance,
  SCORE_WEIGHTS, INVITE_TTL_DAYS,
};
