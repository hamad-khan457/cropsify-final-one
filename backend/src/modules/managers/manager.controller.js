const service = require('./manager.service');
const pay = require('./manager.pay.service');
const { success } = require('../../utils/response.utils');
const { renderInvitePage } = require('./invite.page');

async function search(req, res, next) {
  try {
    const managers = await service.search({
      q: req.query.q,
      location: req.query.location,
      crop: req.query.crop,
      minRating: req.query.minRating,
      limit: Math.min(parseInt(req.query.limit, 10) || 20, 50),
      offset: parseInt(req.query.offset, 10) || 0,
    });
    return success(res, { managers }, 'Managers fetched');
  } catch (err) { next(err); }
}

async function getProfile(req, res, next) {
  try {
    return success(res, { manager: await service.getProfile(req.params.id) });
  } catch (err) { next(err); }
}

async function updateMyProfile(req, res, next) {
  try {
    const profile = await service.updateMyProfile(req.user.sub, {
      location: req.body.location,
      yearsExperience: req.body.yearsExperience,
      specializations: req.body.specializations,
      bio: req.body.bio,
      isAvailable: req.body.isAvailable,
    });
    return success(res, { profile }, 'Profile updated');
  } catch (err) { next(err); }
}

async function myParcels(req, res, next) {
  try {
    return success(res, { parcels: await service.myParcels(req.user.sub) }, 'Assigned parcels fetched');
  } catch (err) { next(err); }
}

async function listAssignments(req, res, next) {
  try {
    const assignments = await service.listAssignments(req.user.sub, req.query.parcelId);
    return success(res, { assignments }, 'Assignments fetched');
  } catch (err) { next(err); }
}

async function assign(req, res, next) {
  try {
    const { assignment, budget, replaced, planStarted } =
      await service.assignManager(req.user.sub, req.body);
    const message = replaced ? `Manager assigned in place of ${replaced.manager_name}` : 'Manager assigned';
    return success(res, { assignment, budget, replaced, planStarted },
      planStarted ? `${message} — the waiting season has started` : message, 201);
  } catch (err) { next(err); }
}

async function updateAssignment(req, res, next) {
  try {
    const assignment = await service.updateAssignment(req.user.sub, req.params.id, {
      permissionLevel: req.body.permissionLevel,
      // Read from the raw body so an explicit null (clear the ceiling) is
      // distinguishable from the field being absent (leave it alone).
      maxExpenseAmount: Object.prototype.hasOwnProperty.call(req.body, 'maxExpenseAmount')
        ? req.body.maxExpenseAmount
        : undefined,
      canCreateTasks: req.body.canCreateTasks,
    });
    return success(res, { assignment }, 'Assignment updated');
  } catch (err) { next(err); }
}

async function revokeAssignment(req, res, next) {
  try {
    await service.revokeAssignment(req.user.sub, req.params.id);
    return success(res, {}, 'Manager removed from parcel');
  } catch (err) { next(err); }
}

async function invite(req, res, next) {
  try {
    const { invitation, token, link, budget } = await service.invite(req.user.sub, req.body);
    // The raw token is shown once so the landowner can relay it themselves if the
    // email never arrives. It is unrecoverable afterwards.
    return success(res, { invitation, token, link, budget }, 'Invitation sent', 201);
  } catch (err) { next(err); }
}

async function listInvitations(req, res, next) {
  try {
    return success(res, { invitations: await service.listInvitations(req.user.sub) });
  } catch (err) { next(err); }
}

async function revokeInvitation(req, res, next) {
  try {
    await service.revokeInvitation(req.user.sub, req.params.id);
    return success(res, {}, 'Invitation revoked');
  } catch (err) { next(err); }
}

async function acceptInvitation(req, res, next) {
  try {
    const assignment = await service.acceptInvitation(req.user.sub, req.body.token);
    return success(res, { assignment }, 'Invitation accepted');
  } catch (err) { next(err); }
}

async function rate(req, res, next) {
  try {
    const rating = await service.rate(req.user.sub, req.params.id, req.body);
    return success(res, { rating }, 'Rating saved', 201);
  } catch (err) { next(err); }
}

async function listRatings(req, res, next) {
  try {
    const ratings = await service.listRatings(req.params.id, { parcelId: req.query.parcelId });
    return success(res, { ratings });
  } catch (err) { next(err); }
}

async function performance(req, res, next) {
  try {
    const result = await service.performance(req.user.sub, req.params.id, {
      parcelId: req.query.parcelId,
    });
    return success(res, result, 'Performance fetched');
  } catch (err) { next(err); }
}

/**
 * GET /invite/:token — the public page the invitation email links to. HTML,
 * not the JSON envelope: it is opened in a phone's browser. Not cached and sends
 * no referrer, because the token in the URL is the invitation's only credential.
 */
async function invitationPage(req, res, next) {
  try {
    const page = await service.invitationPage(req.params.token);
    res.set({ 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' });
    return res.status(page.state === 'not_found' ? 404 : 200).type('html').send(renderInvitePage(page));
  } catch (err) { next(err); }
}

// ── Salary ──────────────────────────────────────────────────────────────────

async function getPay(req, res, next) {
  try {
    const data = await pay.getPay(req.user.sub, req.params.id);
    return success(res, data, 'Salary fetched');
  } catch (err) { next(err); }
}

async function myPay(req, res, next) {
  try {
    const data = await pay.myPay(req.user.sub);
    return success(res, data, 'Your salary fetched');
  } catch (err) { next(err); }
}

async function salarySuggestion(req, res, next) {
  try {
    const data = await pay.suggestion(req.user.sub, req.query.parcelId);
    return success(res, data, 'Salary suggestion');
  } catch (err) { next(err); }
}

/** A landowner's salary change is a proposal: 202 until the manager accepts it. */
async function setSalary(req, res, next) {
  try {
    const proposal = await pay.proposeSalary(req.user.sub, req.params.id, req.body);
    return success(res, { proposal }, 'Sent to the manager to accept', 202);
  } catch (err) { next(err); }
}

async function withdrawSalaryProposal(req, res, next) {
  try {
    const proposal = await pay.withdrawSalaryProposal(req.user.sub, req.params.id);
    return success(res, { proposal }, 'Salary change withdrawn');
  } catch (err) { next(err); }
}

async function acceptSalaryProposal(req, res, next) {
  try {
    const data = await pay.answerSalaryProposal(req.user.sub, req.params.id, { accept: true });
    return success(res, data, 'New salary accepted');
  } catch (err) { next(err); }
}

async function declineSalaryProposal(req, res, next) {
  try {
    const data = await pay.answerSalaryProposal(req.user.sub, req.params.id, { accept: false, note: req.body.note });
    return success(res, data, 'Salary change declined');
  } catch (err) { next(err); }
}

async function recordPayment(req, res, next) {
  try {
    const payment = await pay.recordPayment(req.user.sub, req.params.id, req.body);
    return success(res, { payment }, 'Payment recorded', 201);
  } catch (err) { next(err); }
}

async function voidPayment(req, res, next) {
  try {
    const payment = await pay.voidPayment(req.user.sub, req.params.id, req.params.paymentId, req.body);
    return success(res, { payment }, 'Payment voided');
  } catch (err) { next(err); }
}

async function settle(req, res, next) {
  try {
    const data = await pay.settle(req.user.sub, req.params.id, req.body);
    return success(res, data, data.payment ? 'Salary settled and manager removed' : 'Manager removed');
  } catch (err) { next(err); }
}

module.exports = {
  getPay, myPay, salarySuggestion, setSalary, recordPayment,
  withdrawSalaryProposal, acceptSalaryProposal, declineSalaryProposal, voidPayment, settle,
  invitationPage,
  search, getProfile, updateMyProfile, myParcels,
  listAssignments, assign, updateAssignment, revokeAssignment,
  invite, listInvitations, revokeInvitation, acceptInvitation,
  rate, listRatings, performance,
};
