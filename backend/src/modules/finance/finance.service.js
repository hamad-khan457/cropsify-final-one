const repo = require('./finance.repository');
const { query } = require('../../config/database');
const { assertParcelAccess, accessibleParcelIds } = require('../parcels/parcel.access');
const notifications = require('../notifications/notification.service');
const attachmentRepo = require('../attachments/attachment.repository');

/** FR7.13 / ER23: how far back the duplicate probe looks. */
const DUPLICATE_WINDOW_DAYS = 7;

/** FR7.11: enough description that a receipt can actually be matched to a claim. */
const MIN_DESCRIPTION_LENGTH = 20;

function notFound(what = 'Expense') {
  return Object.assign(new Error(`${what} not found`), { statusCode: 404 });
}

function invalid(message, field) {
  const err = new Error(message);
  err.statusCode = 422;
  if (field) err.errors = [{ field, message }];
  return err;
}

// ---------------------------------------------------------------------------
// Vendors
// ---------------------------------------------------------------------------

/**
 * Vendors belong to the landowner, but a manager submitting an expense needs to
 * pick from the list. Resolve whose list applies from the parcels the caller can
 * reach rather than making managers keep their own.
 */
async function ownerFor(userId) {
  const { rows } = await query(
    `SELECT DISTINCT p.owner_id FROM parcels p
     WHERE p.is_active AND (
       p.owner_id = $1
       OR EXISTS (SELECT 1 FROM parcel_managers pm
                  WHERE pm.parcel_id = p.id AND pm.manager_id = $1 AND pm.is_active))`,
    [userId],
  );
  return rows.map((r) => r.owner_id);
}

async function createVendor(userId, body) {
  return repo.createVendor(userId, body);
}

async function listVendors(userId) {
  const ownerIds = await ownerFor(userId);
  if (!ownerIds.length) return [];
  // A manager working for two landowners sees both lists; each vendor still
  // belongs to exactly one of them.
  const lists = await Promise.all(ownerIds.map((id) => repo.listVendors(id)));
  return lists.flat();
}

async function deleteVendor(userId, id) {
  if (!await repo.deactivateVendor(id, userId)) throw notFound('Vendor');
}

// ---------------------------------------------------------------------------
// Budgets
// ---------------------------------------------------------------------------

async function setBudget(userId, body) {
  // Allocating money is the landowner's decision, never a manager's.
  await assertParcelAccess(userId, body.parcelId, 'owner');

  const existing = await repo.findActiveBudget(body.parcelId, body.season);
  if (existing) {
    throw Object.assign(
      new Error(`A budget for ${body.season} already exists on this parcel. Edit it instead.`),
      { statusCode: 409, details: { budgetId: existing.id } },
    );
  }
  return repo.createBudget({ ...body, createdBy: userId });
}

async function updateBudget(userId, id, body) {
  const budget = await repo.findBudgetById(id);
  if (!budget || !budget.is_active) throw notFound('Budget');
  await assertParcelAccess(userId, budget.parcel_id, 'owner');

  const updated = await repo.updateBudget(id, body);
  if (!updated) throw notFound('Budget');
  return updated;
}

/**
 * The cropping season a date falls in, as Pakistani farming counts it (Karachi
 * time): Rabi is sown in October and harvested by March, so it spans two years
 * ("Rabi 2026-27"); Kharif is April to September ("Kharif 2027").
 */
function currentSeason(date = new Date()) {
  const parts = Object.fromEntries(new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Karachi', year: 'numeric', month: 'numeric',
  }).formatToParts(date).map((p) => [p.type, p.value]));
  const year = Number(parts.year);
  const month = Number(parts.month);

  if (month >= 4 && month <= 9) return `Kharif ${year}`;
  const start = month >= 10 ? year : year - 1;
  return `Rabi ${start}-${String(start + 1).slice(-2)}`;
}

/**
 * Set the parcel's budget to an amount, as part of handing the parcel to a
 * manager. The parcel's live budget is changed if there is one — that is the one
 * expenses are already counted against — and otherwise a budget is opened for the
 * current season, named by the server rather than the client.
 */
async function setParcelBudget(userId, parcelId, amountPkr) {
  await assertParcelAccess(userId, parcelId, 'owner');

  const existing = await repo.findActiveBudget(parcelId, null);
  if (existing) return repo.updateBudget(existing.id, { amountPkr });
  return repo.createBudget({ parcelId, season: currentSeason(), amountPkr, createdBy: userId });
}

/**
 * The budget expenses on a parcel count against now, or null. No access check:
 * for callers that have already established the right to see the parcel (the
 * invitation page, whose token is its credential).
 */
function liveBudget(parcelId) {
  return repo.findActiveBudget(parcelId, null);
}

/** Budgets with utilisation, computed rather than stored (FR7.3). */
async function listBudgets(userId, filters) {
  let parcelIds = await accessibleParcelIds(userId);
  if (filters.parcelId) {
    await assertParcelAccess(userId, filters.parcelId, 'read');
    parcelIds = [filters.parcelId];
  }
  const budgets = await repo.listBudgets(parcelIds, filters);

  return budgets.map((b) => {
    const amount = Number(b.amount_pkr);
    const spent = Number(b.spent_pkr);
    const pending = Number(b.pending_pkr);
    return {
      ...b,
      amount_pkr: amount,
      spent_pkr: spent,
      pending_pkr: pending,
      remaining_pkr: amount - spent,
      utilisation_pct: amount > 0 ? Math.round((spent / amount) * 100) : 0,
      // What utilisation would be if everything awaiting review were approved —
      // the number that tells a landowner whether they are about to overspend.
      projected_pct: amount > 0 ? Math.round(((spent + pending) / amount) * 100) : 0,
      over_threshold: amount > 0 && (spent / amount) * 100 >= b.alert_threshold_pct,
    };
  });
}

// ---------------------------------------------------------------------------
// Expenses
// ---------------------------------------------------------------------------

/**
 * Submit an expense claim (FR7.11-7.15, ER22, ER23).
 *
 * Three things are decided here and not by the client: the submission time, the
 * budget it counts against, and whether it looks like a duplicate.
 */
async function submitExpense(userId, body) {
  const access = await assertParcelAccess(userId, body.parcelId, 'write');

  // CON-9: a claim without evidence must not be creatable at all.
  if (!body.receiptAttachmentId) {
    throw invalid('Attach a photo of the receipt before submitting', 'receiptAttachmentId');
  }
  const receipt = await attachmentRepo.findById(body.receiptAttachmentId);
  if (!receipt || receipt.uploaded_by !== userId) throw notFound('Receipt');
  if (receipt.kind !== 'expense_receipt') {
    throw invalid('That file was not uploaded as a receipt', 'receiptAttachmentId');
  }

  const amount = Number(body.amountPkr);
  if (!(body.description || '').trim() || body.description.trim().length < MIN_DESCRIPTION_LENGTH) {
    throw invalid(
      `Describe what this was for, in at least ${MIN_DESCRIPTION_LENGTH} characters`,
      'description',
    );
  }

  // The manager's ceiling, set by the landowner in parcel_managers. The owner is
  // not bound by it — access.maxExpenseAmount is null for them by construction.
  if (access.maxExpenseAmount !== null && amount > access.maxExpenseAmount) {
    throw invalid(
      `This is above your approval limit of PKR ${access.maxExpenseAmount.toLocaleString()}. `
      + 'Ask the landowner to raise it or to record this themselves.',
      'amountPkr',
    );
  }

  if (body.vendorId) {
    const vendor = await repo.findVendor(body.vendorId);
    if (!vendor || vendor.owner_id !== access.ownerId) {
      throw invalid('That vendor is not on this landowner’s list', 'vendorId');
    }
  }

  const budget = await repo.findActiveBudget(body.parcelId, body.season);
  const duplicate = await repo.findPossibleDuplicate({
    parcelId: body.parcelId, category: body.category, amountPkr: amount,
    windowDays: DUPLICATE_WINDOW_DAYS,
  });

  const expense = await repo.createExpense({
    parcelId: body.parcelId,
    budgetId: budget ? budget.id : null,
    submittedBy: userId,
    category: body.category,
    amountPkr: amount,
    description: body.description.trim(),
    receiptAttachmentId: body.receiptAttachmentId,
    vendorId: body.vendorId,
    isPossibleDuplicate: Boolean(duplicate),
    duplicateOf: duplicate ? duplicate.id : null,
  });

  // The owner reviews it; a manager submitting for themselves is not told twice.
  if (access.ownerId !== userId) {
    await notifications.notify(access.ownerId, 'expense_submitted', {
      title: `New expense: PKR ${amount.toLocaleString()} — ${body.category}`,
      body: duplicate ? 'Flagged as a possible duplicate' : expense.description.slice(0, 120),
      entityType: 'expense',
      entityId: expense.id,
    });
  }

  return { expense, possibleDuplicate: duplicate || null };
}

async function listExpenses(userId, filters) {
  let parcelIds = await accessibleParcelIds(userId);
  if (filters.parcelId) {
    await assertParcelAccess(userId, filters.parcelId, 'read');
    parcelIds = [filters.parcelId];
  }
  return repo.listExpenses(parcelIds, filters);
}

async function getExpense(userId, id) {
  const expense = await repo.findExpenseById(id);
  if (!expense) throw notFound();
  await assertParcelAccess(userId, expense.parcel_id, 'read');
  return repo.findExpenseDetailed(id);
}

/**
 * Approve a claim (FR7.8, FR7.4, ER24).
 *
 * If approving would push utilisation past the budget's alert threshold, the
 * request is refused with the figures attached unless it carries `confirm: true`.
 * The SRS calls for "an explicit warning and a confirmation tap"; making that a
 * server rule rather than a client-side dialog means it cannot be skipped by a
 * client that forgets to show it.
 */
async function approveExpense(userId, id, { confirm, note } = {}) {
  const expense = await repo.findExpenseById(id);
  if (!expense) throw notFound();
  await assertParcelAccess(userId, expense.parcel_id, 'owner');
  if (expense.status !== 'pending') {
    throw invalid(`That expense has already been ${expense.status}`);
  }

  if (expense.budget_id) {
    const budget = await repo.findBudgetById(expense.budget_id);
    const spent = await repo.budgetSpend(expense.budget_id);
    const amount = Number(budget.amount_pkr);
    const afterPct = amount > 0 ? ((spent + Number(expense.amount_pkr)) / amount) * 100 : 0;
    const alreadyOver = amount > 0 && (spent / amount) * 100 >= budget.alert_threshold_pct;

    // Warn on the approval that crosses the line, not on every one after it.
    if (!confirm && !alreadyOver && afterPct >= budget.alert_threshold_pct) {
      throw Object.assign(
        new Error(
          `Approving this takes ${budget.season} to ${Math.round(afterPct)}% of its `
          + `PKR ${amount.toLocaleString()} budget. Confirm to continue.`),
        {
          statusCode: 409,
          details: {
            code: 'BUDGET_THRESHOLD',
            budgetId: budget.id,
            season: budget.season,
            amountPkr: amount,
            spentPkr: spent,
            afterPct: Math.round(afterPct),
            thresholdPct: budget.alert_threshold_pct,
          },
        },
      );
    }
  }

  const approved = await repo.reviewExpense(id, 'approved', { reviewerId: userId, note });
  if (!approved) throw invalid('That expense has already been reviewed. Reload and try again.');

  if (approved.submitted_by && approved.submitted_by !== userId) {
    await notifications.notify(approved.submitted_by, 'expense_approved', {
      title: `Approved: PKR ${Number(approved.amount_pkr).toLocaleString()}`,
      body: note || null,
      entityType: 'expense',
      entityId: id,
    });
  }
  await warnIfBudgetThresholdCrossed(approved);
  return approved;
}

/** FR7.9 / ER24 — the landowner is told once, when the line is crossed. */
async function warnIfBudgetThresholdCrossed(expense) {
  if (!expense.budget_id) return;
  const budget = await repo.findBudgetById(expense.budget_id);
  const spent = await repo.budgetSpend(expense.budget_id);
  const amount = Number(budget.amount_pkr);
  if (amount <= 0) return;

  const pct = (spent / amount) * 100;
  const before = ((spent - Number(expense.amount_pkr)) / amount) * 100;
  if (pct >= budget.alert_threshold_pct && before < budget.alert_threshold_pct) {
    const { rows } = await query('SELECT owner_id, name FROM parcels WHERE id = $1',
                                 [expense.parcel_id]);
    await notifications.notify(rows[0].owner_id, 'budget_threshold', {
      title: `${rows[0].name}: ${Math.round(pct)}% of the ${budget.season} budget used`,
      body: `PKR ${spent.toLocaleString()} of PKR ${amount.toLocaleString()}.`,
      entityType: 'budget',
      entityId: budget.id,
    });
  }
}

/** FR7.9: a rejection without a reason leaves the manager with nothing to act on. */
async function rejectExpense(userId, id, { reason }) {
  const expense = await repo.findExpenseById(id);
  if (!expense) throw notFound();
  await assertParcelAccess(userId, expense.parcel_id, 'owner');
  if (expense.status !== 'pending') {
    throw invalid(`That expense has already been ${expense.status}`);
  }
  if (!reason || !reason.trim()) {
    throw invalid('Tell the manager why this was rejected', 'reason');
  }

  const rejected = await repo.reviewExpense(id, 'rejected', {
    reviewerId: userId, note: reason.trim(),
  });
  if (!rejected) throw invalid('That expense has already been reviewed. Reload and try again.');

  if (rejected.submitted_by && rejected.submitted_by !== userId) {
    await notifications.notify(rejected.submitted_by, 'expense_rejected', {
      title: `Rejected: PKR ${Number(rejected.amount_pkr).toLocaleString()}`,
      body: reason.trim(),
      entityType: 'expense',
      entityId: id,
    });
  }
  return rejected;
}

// ---------------------------------------------------------------------------
// Reporting
// ---------------------------------------------------------------------------

async function summary(userId, filters) {
  let parcelIds = await accessibleParcelIds(userId);
  if (filters.parcelId) {
    await assertParcelAccess(userId, filters.parcelId, 'read');
    parcelIds = [filters.parcelId];
  }
  const data = await repo.summary(parcelIds, filters);
  if (!data) return { approvedPkr: 0, pendingPkr: 0, byCategory: [], budgets: [] };

  const approved = Number(data.totals.approved_pkr);
  const budgets = await listBudgets(userId, { parcelId: filters.parcelId });
  const allocated = budgets.reduce((sum, b) => sum + b.amount_pkr, 0);

  return {
    approvedPkr: approved,
    pendingPkr: Number(data.totals.pending_pkr),
    rejectedPkr: Number(data.totals.rejected_pkr),
    pendingCount: data.totals.pending_count,
    flaggedCount: data.totals.flagged_count,
    allocatedPkr: allocated,
    remainingPkr: allocated - approved,
    byCategory: data.byCategory.map((c) => ({
      category: c.category,
      amountPkr: Number(c.amount_pkr),
      count: c.count,
      // The donut's slice sizes (FR7.2), computed here so every client agrees.
      pct: approved > 0 ? Math.round((Number(c.amount_pkr) / approved) * 100) : 0,
    })),
    budgets,
  };
}

/** One CSV cell, quoted so a description containing a comma cannot shift columns. */
function csvCell(value) {
  if (value === null || value === undefined) return '';
  const text = value instanceof Date ? value.toISOString() : String(value);
  return /[",\n\r]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
}

async function exportCsv(userId, filters) {
  let parcelIds = await accessibleParcelIds(userId);
  if (filters.parcelId) {
    await assertParcelAccess(userId, filters.parcelId, 'read');
    parcelIds = [filters.parcelId];
  }
  const rows = await repo.exportRows(parcelIds, filters);

  const headers = ['Submitted', 'Parcel', 'Category', 'Amount (PKR)', 'Description', 'Status',
                   'Reviewed', 'Review note', 'Submitted by', 'Reviewed by', 'Vendor', 'Receipt'];
  const lines = [headers.join(',')];
  for (const r of rows) {
    lines.push([
      r.submitted_at, r.parcel, r.category, r.amount_pkr, r.description, r.status,
      r.reviewed_at, r.review_note, r.submitted_by, r.reviewed_by, r.vendor,
      r.has_receipt ? 'yes' : 'no',
    ].map(csvCell).join(','));
  }
  return lines.join('\n');
}

/**
 * Who may see a receipt: anyone who can read the parcel of the expense it backs -
 * the landowner approving the claim as much as the manager who photographed it.
 */
async function canSeeReceipt(userId, attachmentId) {
  const { resolveAccess } = require('../parcels/parcel.access');
  for (const parcelId of await repo.parcelsForReceipt(attachmentId)) {
    if (await resolveAccess(userId, parcelId)) return true;
  }
  return false;
}

module.exports = {
  canSeeReceipt,
  createVendor, listVendors, deleteVendor,
  setBudget, updateBudget, listBudgets, setParcelBudget, liveBudget, currentSeason,
  submitExpense, listExpenses, getExpense, approveExpense, rejectExpense,
  summary, exportCsv,
  DUPLICATE_WINDOW_DAYS, MIN_DESCRIPTION_LENGTH,
};
