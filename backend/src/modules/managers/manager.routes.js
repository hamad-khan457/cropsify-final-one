const { Router } = require('express');
const controller = require('./manager.controller');
const v = require('./manager.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');

const router = Router();

router.use(authenticate);

// ── The manager's own surface ───────────────────────────────────────────────
// Declared before '/:id' so "me" is never read as a manager id.
router.get('/me/parcels',   authorize('manager'),                               controller.myParcels);
router.put('/me/profile',   authorize('manager'), v.profileValidator, validate, controller.updateMyProfile);
router.post('/invitations/accept',
            authorize('manager'), v.acceptInviteValidator, validate,            controller.acceptInvitation);

// ── Assignments ─────────────────────────────────────────────────────────────
// Reading is open to anyone with parcel access; writing is the landowner's alone,
// enforced again in the service via assertParcelAccess(..., 'owner') so the rule
// holds even if this route is ever remounted.
router.get('/assignments',    v.parcelQueryValidator,       validate, controller.listAssignments);
// Salary (manager.pay.service). Read by the parcel's landowner or that manager;
// every write is the landowner's. Earned / paid / owed are always computed here.
router.get('/me/pay',          authorize('manager'),                                    controller.myPay);
router.get('/salary-suggestion', authorize('landowner'), v.suggestionValidator, validate, controller.salarySuggestion);
router.get('/assignments/:id/pay',  v.assignmentIdValidator, validate,                  controller.getPay);
// A salary change is proposed by the landowner and answered by the manager.
router.put('/assignments/:id/salary', authorize('landowner'), v.setSalaryValidator, validate, controller.setSalary);
router.delete('/assignments/:id/salary-proposal', authorize('landowner'), v.assignmentIdValidator, validate,
  controller.withdrawSalaryProposal);
router.post('/assignments/:id/salary-proposal/accept', authorize('manager'), v.assignmentIdValidator, validate,
  controller.acceptSalaryProposal);
router.post('/assignments/:id/salary-proposal/decline', authorize('manager'), v.declineSalaryValidator, validate,
  controller.declineSalaryProposal);
router.post('/assignments/:id/payments', authorize('landowner'), v.paymentValidator, validate,
  controller.recordPayment);
router.post('/assignments/:id/payments/:paymentId/void', authorize('landowner'), v.voidPaymentValidator,
  validate, controller.voidPayment);
router.post('/assignments/:id/settle', authorize('landowner'), v.settleValidator, validate, controller.settle);
router.post('/assignments',   authorize('landowner'), v.assignValidator,           validate, controller.assign);
router.patch('/assignments/:id',
                              authorize('landowner'), v.updateAssignmentValidator, validate, controller.updateAssignment);
router.delete('/assignments/:id',
                              authorize('landowner'), v.assignmentIdValidator,     validate, controller.revokeAssignment);

// ── Invitations (landowner) ─────────────────────────────────────────────────
router.get('/invitations',        authorize('landowner'),                            controller.listInvitations);
router.post('/invitations',       authorize('landowner'), v.inviteValidator, validate, controller.invite);
router.delete('/invitations/:id', authorize('landowner'), v.assignmentIdValidator, validate, controller.revokeInvitation);

// ── Discovery and scoring ───────────────────────────────────────────────────
router.get('/search', authorize('landowner'), v.searchValidator, validate, controller.search);

router.get('/:id',             v.managerIdValidator, validate, controller.getProfile);
router.get('/:id/performance', [...v.managerIdValidator, ...v.optionalParcelQueryValidator], validate,
                               controller.performance);
router.get('/:id/ratings',     [...v.managerIdValidator, ...v.optionalParcelQueryValidator], validate,
                               controller.listRatings);
router.post('/:id/ratings',    authorize('landowner'), v.rateValidator, validate, controller.rate);

module.exports = router;
