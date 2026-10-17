const { Router } = require('express');
const controller = require('./users.controller');
const {
  updateProfileValidator,
  changePasswordValidator,
  setPhotoValidator,
  requestEmailChangeValidator,
  confirmEmailChangeValidator,
  notificationPrefsValidator,
  deactivateValidator,
} = require('./users.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { authLimiter } = require('../../middleware/rateLimiter.middleware');

const router = Router();

// All user routes require authentication
router.use(authenticate);

router.get('/me',                                                     controller.getProfile);
router.patch('/me',               updateProfileValidator,    validate, controller.updateProfile);
router.put('/me/password',        changePasswordValidator,   validate, controller.changePassword);
// The picture is uploaded first (POST /attachments, kind=profile_photo), then chosen here.
router.put('/me/photo',           setPhotoValidator,         validate, controller.setPhoto);
router.delete('/me/photo',                                            controller.removePhoto);
// Changing email: a code goes to the new address, and the change happens when it comes back.
router.post('/me/email',          authLimiter, requestEmailChangeValidator, validate, controller.requestEmailChange);
router.post('/me/email/verify',   authLimiter, confirmEmailChangeValidator, validate, controller.confirmEmailChange);
router.get('/me/notifications',                                       controller.getNotificationPrefs);
router.put('/me/notifications',   notificationPrefsValidator,validate, controller.updateNotificationPrefs);
router.delete('/me',              deactivateValidator,       validate, controller.deactivateAccount);
router.get('/me/export',                                              controller.exportData);

module.exports = router;