const service = require('./support.service');
const { success } = require('../../utils/response.utils');

// --- the user's side --------------------------------------------------------

async function home(req, res, next) {
  try {
    return success(res, await service.home(req.user), 'Help centre fetched');
  } catch (err) { next(err); }
}

async function listTickets(req, res, next) {
  try {
    return success(res, { tickets: await service.listTickets(req.user) }, 'Requests fetched');
  } catch (err) { next(err); }
}

async function getTicket(req, res, next) {
  try {
    return success(res, await service.getTicket(req.user, req.params.id), 'Request fetched');
  } catch (err) { next(err); }
}

async function createTicket(req, res, next) {
  try {
    const ticket = await service.createTicket(req.user, req.body);
    return success(res, ticket, `Request #${ticket.ref} sent — we will reply here`, 201);
  } catch (err) { next(err); }
}

async function reply(req, res, next) {
  try {
    return success(res, await service.reply(req.user, req.params.id, req.body), 'Message sent', 201);
  } catch (err) { next(err); }
}

async function rate(req, res, next) {
  try {
    return success(res, await service.rate(req.user, req.params.id, req.body), 'Thank you for the rating');
  } catch (err) { next(err); }
}

// --- the team's side (admin panel) -------------------------------------------

async function adminQueue(req, res, next) {
  try {
    const result = await service.adminQueue({
      status: req.query.status || 'active',
      priority: req.query.priority,
      q: req.query.q,
      limit: req.query.limit || 50,
      offset: req.query.offset || 0,
    });
    return success(res, result, 'Support queue fetched');
  } catch (err) { next(err); }
}

async function adminTicket(req, res, next) {
  try {
    return success(res, await service.adminTicket(req.params.id), 'Request fetched');
  } catch (err) { next(err); }
}

async function adminReply(req, res, next) {
  try {
    return success(res, await service.adminReply(req.user.sub, req.params.id, req.body), 'Reply sent', 201);
  } catch (err) { next(err); }
}

async function adminResolve(req, res, next) {
  try {
    return success(res, await service.adminResolve(req.user.sub, req.params.id, req.body), 'Request resolved');
  } catch (err) { next(err); }
}

async function adminFaqs(req, res, next) {
  try {
    return success(res, { faqs: await service.adminFaqs() }, 'FAQs fetched');
  } catch (err) { next(err); }
}

async function adminCreateFaq(req, res, next) {
  try {
    return success(res, await service.adminCreateFaq(req.user.sub, req.body), 'FAQ added', 201);
  } catch (err) { next(err); }
}

async function adminUpdateFaq(req, res, next) {
  try {
    return success(res, await service.adminUpdateFaq(req.user.sub, req.params.id, req.body), 'FAQ saved');
  } catch (err) { next(err); }
}

module.exports = {
  home, listTickets, getTicket, createTicket, reply, rate,
  adminQueue, adminTicket, adminReply, adminResolve, adminFaqs, adminCreateFaq, adminUpdateFaq,
};
