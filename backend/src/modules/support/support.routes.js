const { Router } = require('express');
const controller = require('./support.controller');
const v = require('./support.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');

const router = Router();

// Every role that uses the app can ask for help. Admins answer from the panel
// (support.admin.routes.js); they have no requests of their own.
// Everything below is scoped to req.user.sub: a request belongs to one person.
router.use(authenticate, authorize('landowner', 'manager', 'worker'));

router.get('/',                      controller.home);
router.get('/tickets',               controller.listTickets);
router.post('/tickets',              v.createTicketValidator, validate, controller.createTicket);
router.get('/tickets/:id',           v.ticketIdValidator,     validate, controller.getTicket);
router.post('/tickets/:id/messages', v.replyValidator,        validate, controller.reply);
router.post('/tickets/:id/rating',   v.rateValidator,         validate, controller.rate);

module.exports = router;
