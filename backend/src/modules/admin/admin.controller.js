const adminService = require('./admin.service');
const managerPay = require('../managers/manager.pay.service');
const { success } = require('../../utils/response.utils');

async function getStats(req, res, next) {
  try {
    const stats = await adminService.getStats();
    return success(res, { stats });
  } catch (err) { next(err); }
}

async function listUsers(req, res, next) {
  try {
    const { search, role, status, page, limit } = req.query;
    const result = await adminService.listUsers({ search, role, status, page, limit });
    return success(res, result);
  } catch (err) { next(err); }
}

async function getUserById(req, res, next) {
  try {
    const user = await adminService.getUserById(req.params.id);
    return success(res, { user });
  } catch (err) { next(err); }
}

async function setUserStatus(req, res, next) {
  try {
    const { isActive, reason } = req.body;
    const user = await adminService.setUserStatus(req.user, req.params.id, isActive, reason);
    return success(res, { user }, `User ${isActive ? 'activated' : 'deactivated'} successfully`);
  } catch (err) { next(err); }
}

async function bulkSetUserStatus(req, res, next) {
  try {
    const { userIds, isActive, reason } = req.body;
    const data = await adminService.bulkSetUserStatus(req.user, userIds, isActive, reason);
    return success(res, data, `${data.changed} account(s) ${isActive ? 'activated' : 'deactivated'}`
      + (data.failed ? `, ${data.failed} not changed` : ''));
  } catch (err) { next(err); }
}

async function sendRecovery(req, res, next) {
  try {
    const data = await adminService.sendRecovery(req.user, req.params.id, req.body.method, req.body.reason);
    return success(res, data, data.method === 'reset_code'
      ? `A reset code was sent to ${data.email}` : `A reset link was sent to ${data.email}`);
  } catch (err) { next(err); }
}

async function setUserPlan(req, res, next) {
  try {
    const billing = await adminService.grantPlan(req.user, req.params.id, req.body.pro);
    return success(res, { billing }, req.body.pro ? 'Pro granted' : 'Pro removed');
  } catch (err) { next(err); }
}

async function listAudit(req, res, next) {
  try {
    const { action, targetId, page, limit } = req.query;
    return success(res, await adminService.listAudit({ action, targetId, page, limit }), 'Admin audit log');
  } catch (err) { next(err); }
}

// ── Platform oversight (FR10.2, FR10.5, FR10.6, FR10.7) ─────────────────────

async function taskInsights(req, res, next) {
  try {
    const data = await adminService.taskInsights({ from: req.query.from, to: req.query.to });
    return success(res, data, 'Task insights');
  } catch (err) { next(err); }
}

async function financeInsights(req, res, next) {
  try {
    const data = await adminService.financeInsights({ from: req.query.from, to: req.query.to });
    return success(res, data, 'Financial oversight');
  } catch (err) { next(err); }
}

async function platformActivity(req, res, next) {
  try {
    return success(res, await adminService.platformActivity(), 'Platform activity');
  } catch (err) { next(err); }
}

async function jobHealth(req, res, next) {
  try {
    return success(res, { jobs: await adminService.jobHealth() }, 'Scheduled job health');
  } catch (err) { next(err); }
}

async function getSalaryScale(req, res, next) {
  try {
    return success(res, await managerPay.getScale(), 'Manager salary scale');
  } catch (err) { next(err); }
}

async function publishSalaryScale(req, res, next) {
  try {
    const data = await adminService.publishSalaryScale(req.user, req.body);
    return success(res, data, 'Salary scale published', 201);
  } catch (err) { next(err); }
}

module.exports = {
  getSalaryScale, publishSalaryScale, listAudit,
  taskInsights,
  financeInsights,
  platformActivity,
  jobHealth, getStats, listUsers, getUserById, setUserStatus, setUserPlan,
  bulkSetUserStatus, sendRecovery };