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
