const repo = require('./admin.repository');
const authRepo = require('../auth/auth.repository');

async function listUsers({ search, role, status, page = 1, limit = 20 }) {
  const safePage  = Math.max(1, parseInt(page, 10) || 1);
  const safeLimit = Math.min(100, Math.max(1, parseInt(limit, 10) || 20));
  const offset    = (safePage - 1) * safeLimit;
  const { users, total } = await repo.listUsers({ search, role, status, limit: safeLimit, offset });
  return {
    users,
    pagination: {
      total,
      page:  safePage,
      limit: safeLimit,
      pages: Math.ceil(total / safeLimit),
    },
  };
}

async function getUserById(id) {
  const user = await repo.getUserById(id);
  if (!user) throw Object.assign(new Error('User not found'), { statusCode: 404 });
  // Why the account is in its current state, when an admin put it there.
  const change = await auditRepo.latestStatusChange(id);
  return {
    ...user,
    status_reason: change ? change.reason : null,
    status_changed_at: change ? change.created_at : null,
    status_changed_by: change ? change.admin_email : null,
  };
}

/**
 * FR10.7: suspend or reactivate with a reason the user is told.
 *
 * The status change and its audit entry commit together — a suspension with no
 * record of who did it, or a record of one that did not happen, is not possible.
 * The email goes after the commit and its failure is only logged: a mail server
 * being down must not undo, or block, a suspension.
 */
async function setUserStatus(admin, targetId, isActive, reason) {
  if (admin.sub === targetId) {
    throw Object.assign(new Error('Cannot change your own status'), { statusCode: 400 });
  }
  const { transaction } = require('../../config/database');
  const user = await transaction(async (client) => {
    const updated = await repo.setUserStatus(targetId, isActive, client);
    if (!updated) throw Object.assign(new Error('User not found'), { statusCode: 404 });
    await recordAudit(admin, {
      action: isActive ? 'user.activate' : 'user.deactivate',
      targetType: 'user',
      targetId,
      reason,
    }, client);
    return updated;
  });

  // Revoke all sessions when deactivating
  if (!isActive) await authRepo.revokeAllUserTokens(targetId);

  if (user.email) {
    const { sendAccountStatusEmail } = require('../../utils/email.utils');
    sendAccountStatusEmail(user.email, { name: user.full_name, isActive, reason })
      .catch((err) => console.error('[admin] account status email failed', err.message));
  }
  return { ...user, status_reason: reason };
}

/**
 * Suspend or reactivate several accounts at once (M10 FE-1), with one reason.
 * Each goes through setUserStatus, so each gets its own audit row, email and,
 * when suspended, signed-out sessions. One that fails (the admin's own account,
 * an unknown id) is reported in the results; the others still go through.
 */
async function bulkSetUserStatus(admin, userIds, isActive, reason) {
  const results = [];
  for (const id of [...new Set(userIds)]) {
    try {
      const user = await setUserStatus(admin, id, isActive, reason);
      results.push({ id, ok: true, email: user.email, is_active: user.is_active });
    } catch (err) {
      results.push({ id, ok: false, error: err.statusCode && err.statusCode < 500 ? err.message : 'Failed' });
    }
  }
  return { results, changed: results.filter((r) => r.ok).length, failed: results.filter((r) => !r.ok).length };
}

/**
 * Account recovery from the panel (M10 FE-1): send the user a password-reset link
 * or a 6-digit reset code, through the same paths as "Forgot password". Only to
 * the account's own address, never to an address the admin types; logged.
 */
async function sendRecovery(admin, targetId, method, reason) {
  const user = await repo.getUserById(targetId);
  if (!user) throw Object.assign(new Error('User not found'), { statusCode: 404 });
  if (!user.is_active) {
    throw Object.assign(new Error('This account is suspended. Reactivate it before sending a reset.'),
      { statusCode: 409 });
  }
  if (!user.email) {
    throw Object.assign(new Error('This account has no email address to send a reset to.'),
      { statusCode: 409 });
  }
  const auth = require('../auth/auth.service');
  if (method === 'reset_code') await auth.forgotPasswordOtp(user.email);
  else await auth.forgotPassword(user.email);
  await recordAudit(admin, {
    action: 'user.recovery', targetType: 'user', targetId, reason,
    detail: { method },
  });
  return { email: user.email, method };
}

async function getStats() {
  return repo.getStats();
}


// ---------------------------------------------------------------------------
// Admin audit log (NFR-S5)
// ---------------------------------------------------------------------------

const auditRepo = require('./admin.audit.repository');

/** `admin` is the verified JWT payload ({ sub, email }), never request input. */
function recordAudit(admin, entry, client = null) {
  return auditRepo.insert(client, { adminId: admin.sub, adminEmail: admin.email, ...entry });
}

async function listAudit({ action, targetId, page = 1, limit = 50 }) {
  const safePage  = Math.max(1, parseInt(page, 10) || 1);
  const safeLimit = Math.min(100, Math.max(1, parseInt(limit, 10) || 50));
  const { entries, total } = await auditRepo.list({
    action, targetId, limit: safeLimit, offset: (safePage - 1) * safeLimit,
  });
  return {
    entries,
    pagination: { total, page: safePage, limit: safeLimit, pages: Math.ceil(total / safeLimit) },
  };
}

/** Pro without payment, recorded. The grant happens first: a refused grant leaves no entry. */
async function grantPlan(admin, userId, pro) {
  const billingService = require('../billing/billing.service');
  const billing = await billingService.grant(userId, pro);
  await recordAudit(admin, {
    action: pro ? 'plan.grant' : 'plan.revoke',
    targetType: 'user',
    targetId: userId,
    detail: { plan: billing.plan, source: billing.source },
  });
  return billing;
}

async function publishSalaryScale(admin, body) {
  const managerPay = require('../managers/manager.pay.service');
  const result = await managerPay.publishScale(admin.sub, body);
  await recordAudit(admin, {
    action: 'salary_scale.publish',
    targetType: 'salary_scale',
    reason: String(body.note).trim(),
    detail: {
      scaleId: result.scale.id,
      bands: result.scale.bands,
      reratedAssignments: result.reratedAssignments,
    },
  });
  return result;
}


// ---------------------------------------------------------------------------
// Platform oversight (FR10.2, FR10.5, FR10.6, FR10.7)
// ---------------------------------------------------------------------------

const insights = require('./admin.insights.repository');

const num = (v) => (v === null || v === undefined ? null : Number(v));

/** FR10.6: how work flows across every account. */
async function taskInsights(filters) {
  const { totals, mostDelayed, bySource } = await insights.taskInsights(filters);
  const total = totals.total;

  return {
    total,
    approved: totals.approved,
    open: totals.open,
    overdue: totals.overdue,
    escalated: totals.escalated,
    cancelled: totals.cancelled,
    completionRate: total ? Math.round((totals.approved / total) * 100) : null,
    avgHoursToApprove: num(totals.avg_hours_to_approve),
    // Grouped by title, which only means anything where wording recurs — the
    // count is returned so a "bottleneck" of one is visible as one.
    mostDelayed: mostDelayed.map((d) => ({
      title: d.title,
      total: d.total,
      escalated: d.escalated,
      avgHours: num(d.avg_hours),
    })),
    bySource: bySource.map((s) => ({
      source: s.source,
      total: s.total,
      approved: s.approved,
      // How much of the platform's work each agent is generating. The SRS's
      // whole claim is that this number should not be zero.
      share: total ? Math.round((s.total / total) * 100) : 0,
    })),
  };
}

/** FR10.7: spending across every landowner account. */
async function financeInsights(filters) {
  const { totals, byCategory, budgets, anomalies } = await insights.financeInsights(filters);
  const approved = Number(totals.approved_pkr);

  return {
    totalClaims: totals.total,
    approvedPkr: approved,
    pendingPkr: Number(totals.pending_pkr),
    rejectedPkr: Number(totals.rejected_pkr),
    flaggedCount: totals.flagged,
    rejectionRate: totals.total
      ? Math.round((totals.rejected_count / totals.total) * 100)
      : null,
    byCategory: byCategory.map((c) => ({
      category: c.category,
      count: c.count,
      amountPkr: Number(c.amount_pkr),
      pct: approved > 0 ? Math.round((Number(c.amount_pkr) / approved) * 100) : 0,
    })),
    budgets: budgets.map((b) => {
      const amount = Number(b.amount_pkr);
      const spent = Number(b.spent_pkr);
      return {
        id: b.id,
        season: b.season,
        parcelName: b.parcel_name,
        ownerName: b.owner_name,
        amountPkr: amount,
        spentPkr: spent,
        utilisationPct: amount > 0 ? Math.round((spent / amount) * 100) : null,
        thresholdPct: b.alert_threshold_pct,
        overThreshold: amount > 0 && (spent / amount) * 100 >= b.alert_threshold_pct,
      };
    }),
    anomalies: anomalies.map((a) => ({
      id: a.id,
      category: a.category,
      amountPkr: Number(a.amount_pkr),
      description: a.description,
      status: a.status,
      reason: a.reason,
      categoryMeanPkr: num(a.category_mean_pkr),
      parcelName: a.parcel_name,
      ownerName: a.owner_name,
      submittedByName: a.submitted_by_name,
      submittedAt: a.submitted_at,
    })),
  };
}

const platformActivity = () => insights.platformActivity();

/**
 * FR10.2: what the scheduler actually did, not what it is configured to do.
 *
 * A job whose last run is hours past its interval is stale — reported as such
 * rather than left for an admin to work out from timestamps.
 */
async function jobHealth() {
  const { JOBS } = require('../../jobs');
  const settings = require('../settings/settings.service');
  const runs = await insights.jobHealth();
  const byName = Object.fromEntries(runs.map((r) => [r.job_name, r]));
  const off = new Set();
  for (const [name, job] of Object.entries(JOBS)) {
    if (job.flag && !(await settings.get(job.flag))) off.add(name);
  }

  return Object.entries(JOBS).map(([name, job]) => {
    const last = byName[name];
    const ageMinutes = last
      ? Math.round((Date.now() - new Date(last.started_at)) / 60000)
      : null;
    return {
      name,
      everyMinutes: job.everyMinutes,
      lastRunAt: last ? last.started_at : null,
      status: last ? last.status : 'never run',
      detail: last ? last.detail : null,
      ageMinutes,
      // An admin switched it off (system settings): it still runs, says so, and skips.
      switchedOff: off.has(name),
      // Twice the interval, so one slow run is not reported as a fault.
      stale: ageMinutes === null || ageMinutes > job.everyMinutes * 2,
    };
  });
}

module.exports = {
  taskInsights,
  financeInsights,
  platformActivity,
  jobHealth, listUsers, getUserById, setUserStatus, bulkSetUserStatus, sendRecovery, getStats,
  recordAudit, listAudit, grantPlan, publishSalaryScale };