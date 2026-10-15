const { Router } = require('express');
const controller = require('./support.controller');
const v = require('./support.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');

const router = Router();

// The Cropsify team's side: the queue of requests, answering them, and the
// help centre's content. Mounted at /api/v1/admin/support.
router.use(authenticate, authorize('admin'));

router.get('/tickets',               v.queueValidator,      validate, controller.adminQueue);
router.get('/tickets/:id',           v.ticketIdValidator,   validate, controller.adminTicket);
router.post('/tickets/:id/messages', v.adminReplyValidator, validate, controller.adminReply);
router.post('/tickets/:id/resolve',  v.resolveValidator,    validate, controller.adminResolve);

// FAQs are unpublished rather than deleted, so a wrong edit can be undone.
router.get('/faqs',                                          controller.adminFaqs);
router.post('/faqs',                 v.createFaqValidator,  validate, controller.adminCreateFaq);
router.put('/faqs/:id',              v.updateFaqValidator,  validate, controller.adminUpdateFaq);

module.exports = router;
