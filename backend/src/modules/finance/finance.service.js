const repo = require('./finance.repository');
const { query } = require('../../config/database');
const { assertParcelAccess, accessibleParcelIds, ownedParcelIds } = require('../parcels/parcel.access');
const notifications = require('../notifications/notification.service');
const attachmentRepo = require('../attachments/attachment.repository');
const usersRepo = require('../users/users.repository');
const parcelRepo = require('../parcels/parcel.repository');
const mailer = require('../../utils/email.utils');
const { signAttachmentLink, verifyAttachmentLink } = require('../../utils/jwt.utils');
const { toPdf } = require('../../utils/tabular.utils');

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

/**
 * One vendor's purchases and pricing history per category (FR7.5). Visible to
 * whoever can see that landowner's vendor list, but only the purchases on
 * parcels the caller can reach — a manager sees what was bought for their land.
 */
async function vendorExpenses(userId, vendorId) {
  const vendor = await repo.findVendor(vendorId);
  if (!vendor || !(await ownerFor(userId)).includes(vendor.owner_id)) throw notFound('Vendor');

  const parcelIds = await accessibleParcelIds(userId);
  const [purchases, history, record] = await Promise.all([
    repo.vendorPurchases(vendorId, parcelIds),
    repo.vendorPriceHistory(vendorId, parcelIds),
    repo.vendorRecordStats(vendorId, parcelIds),
  ]);
  const share = (n, of) => (of ? Math.round((n / of) * 100) : null);

  return {
    vendor: {
      id: vendor.id, name: vendor.name, phone: vendor.phone,
      payment_terms: vendor.payment_terms, notes: vendor.notes,
    },
    purchases: purchases.map((p) => ({ ...p, amount_pkr: Number(p.amount_pkr) })),
    byCategory: history.map((h) => ({
      category: h.category,
      count: h.count,
      totalPkr: Number(h.total_pkr),
      avgPkr: Math.round(Number(h.avg_pkr)),
      minPkr: Number(h.min_pkr),
      maxPkr: Number(h.max_pkr),
      firstAt: h.first_at,
      lastAt: h.last_at,
      // Pricing consistency: how far apart its dearest and cheapest bills are.
      // Amounts, not unit prices (an expense records no quantity), so read it
      // as a spread of bills, not of the price per bag.
      spreadRatio: Number(h.min_pkr) > 0 ? Math.round((Number(h.max_pkr) / Number(h.min_pkr)) * 10) / 10 : null,
    })),
    // M7 FE-5: delivery from the managers' "on time?" answers; record quality
    // from how its expenses fared at review.
    performance: {
      expenses: record?.total || 0,
      deliveryAnswered: record?.delivery_answered || 0,
      onTimePct: share(record?.delivered_on_time || 0, record?.delivery_answered || 0),
      rejectedPct: share(record?.rejected || 0, record?.total || 0),
      duplicatePct: share(record?.duplicates || 0, record?.total || 0),
    },
  };
}

// ---------------------------------------------------------------------------
// Crop cycles (M7 FE-4): profit and loss per seasonal plan, and cost per acre
// ---------------------------------------------------------------------------

const isoDate = (d) => (d instanceof Date ? d : new Date(d)).toISOString().slice(0, 10);
const shiftDays = (d, days) => {
  const t = new Date(`${isoDate(d)}T00:00:00Z`);
  t.setUTCDate(t.getUTCDate() + days);
  return isoDate(t);
};
const money = (v) => (v === null || v === undefined ? null : Math.round(Number(v)));

/**
 * Every crop cycle (seasonal plan) the user can see, with what it cost and earned.
 *
 * Costs are approved expenses on the parcel from 30 days before sowing to 15 days
 * after harvest - expenses are not tied to a plan, so the window is the rule, and
 * the response states it. Revenue is the recorded harvest sales; with none yet it
 * is the projection the plan was accepted on (basis 'projected'), never mixed.
 */
async function cropCycles(userId, { parcelId } = {}) {
  let parcelIds = await accessibleParcelIds(userId);
  if (parcelId) {
    await assertParcelAccess(userId, parcelId, 'read');
    parcelIds = [parcelId];
  }
  const plans = await repo.cropCycles(parcelIds, parcelId || null);
  const ids = plans.map((p) => p.id);
  const [costs, sales, comparison] = await Promise.all([
    repo.cycleCosts(ids), repo.salesForPlans(ids), repo.parcelCostComparison(parcelIds),
  ]);

  const cycles = plans.map((p) => {
    const byCategory = costs.filter((c) => c.plan_id === p.id)
      .map((c) => ({ category: c.category, amountPkr: money(c.amount_pkr), count: c.count }));
    const costPkr = byCategory.reduce((sum, c) => sum + c.amountPkr, 0);
    const revenue = p.sales_count > 0
      ? { basis: 'actual', amountPkr: money(p.sales_pkr) }
      : p.projected_revenue_pkr !== null
        ? { basis: 'projected', amountPkr: money(p.projected_revenue_pkr) }
        : { basis: 'none', amountPkr: null };
    const profit = revenue.amountPkr === null ? null : revenue.amountPkr - costPkr;
    const acres = p.area_acres === null ? null : Number(p.area_acres);
    return {
      plan_id: p.id, parcel_id: p.parcel_id, parcel_name: p.parcel_name,
      crop_id: p.crop_id, crop_name: p.crop_name, season: p.season, status: p.status,
      sowing_date: isoDate(p.sowing_date), harvest_date: isoDate(p.harvest_date), area_acres: acres,
      cost_window: { from: shiftDays(p.sowing_date, -repo.CYCLE_COST_DAYS_BEFORE),
                     to: shiftDays(p.harvest_date, repo.CYCLE_COST_DAYS_AFTER) },
      cost_pkr: costPkr,
      cost_by_category: byCategory,
      projected_cost_pkr: money(p.projected_cost_pkr),
      revenue,
      profit_pkr: profit,
      profit_per_acre_pkr: profit === null || !acres ? null : Math.round(profit / acres),
      sales: sales.filter((s) => s.plan_id === p.id).map((s) => ({
        id: s.id, quantity_40kg: Number(s.quantity_40kg), price_pkr_per_40kg: Number(s.price_pkr_per_40kg),
        amount_pkr: money(s.amount_pkr), buyer: s.buyer, sold_on: isoDate(s.sold_on),
      })),
    };
  });

  return {
    cycles,
    // FE-4's "basic cost comparison across parcels": the last 12 months' approved
    // spending over each parcel's measured area.
    comparison: comparison.map((c) => {
      const acres = c.area_acres === null ? null : Number(c.area_acres);
      const cost = money(c.cost_pkr);
      return { parcel_id: c.parcel_id, parcel_name: c.parcel_name, area_acres: acres, cost_pkr: cost,
               cost_per_acre_pkr: acres ? Math.round(cost / acres) : null };
    }),
  };
}

/** Record a sale of a crop cycle's harvest. The amount is computed here, not sent. */
async function recordSale(userId, planId, { quantity40kg, pricePkrPer40kg, buyer, soldOn }) {
  const plan = await repo.findPlanForSale(planId);
  if (!plan) throw notFound('Crop plan');
  await assertParcelAccess(userId, plan.parcel_id, 'write');
  const today = shiftDays(new Date(Date.now() + 5 * 3600 * 1000), 0);   // Pakistan's date
  if (soldOn > today) throw invalid('A sale cannot be dated in the future', 'soldOn');
  const quantity = Number(quantity40kg);
  const price = Number(pricePkrPer40kg);
  return repo.insertSale({
    planId, parcelId: plan.parcel_id, recordedBy: userId, quantity40kg: quantity,
    pricePerKg40: price, amountPkr: Math.round(quantity * price * 100) / 100,
    buyer: buyer?.trim() || null, soldOn,
  });
}

async function deleteSale(userId, saleId) {
  const sale = await repo.findSale(saleId);
  if (!sale) throw notFound('Sale');
  await assertParcelAccess(userId, sale.parcel_id, 'write');
  await repo.deleteSale(saleId);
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
  return repo.createBudget({ ...body, alertThresholdPct: await alertPctOrDefault(body.alertThresholdPct), createdBy: userId });
}

/** The landowner's own threshold, else the platform default an admin sets (FE-3). */
async function alertPctOrDefault(chosen) {
  if (chosen !== undefined && chosen !== null) return chosen;
  return require('../settings/settings.service').get('budget_alert_default_pct');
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
  return repo.createBudget({
    parcelId, season: currentSeason(), amountPkr,
    alertThresholdPct: await alertPctOrDefault(), createdBy: userId,
  });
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
    // M7 FE-5: only meaningful when a vendor delivered it; otherwise not recorded.
    deliveredOnTime: body.vendorId && typeof body.deliveredOnTime === 'boolean'
      ? body.deliveredOnTime : null,
    // Only a manager can be owed back; the landowner paying themselves owes nobody.
    paidBySubmitter: body.paidBySubmitter === true && access.ownerId !== userId,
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
      body: approved.paid_by_submitter
        ? `You paid this yourself, so it is now owed back to you — it shows in My pay.${note ? ` ${note}` : ''}`
        : note || null,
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
    // The AI farm agent weighs the open tasks against what is left (never throws).
    await require('../agents/agents.triggers').onBudgetThreshold(expense.parcel_id, {
      pct, thresholdPct: budget.alert_threshold_pct, season: budget.season });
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

const paisa = (n) => Math.round(n * 100) / 100;

/**
 * The categorised summary per parcel (FR7.5, M7 FE-6): for each parcel, each
 * category's count and approved / pending / rejected totals, then the parcel's
 * total. Built from the export rows themselves, so it always adds up to them.
 */
function categorySummary(rows) {
  const parcels = new Map();
  for (const r of rows) {
    if (!parcels.has(r.parcel)) parcels.set(r.parcel, new Map());
    const cats = parcels.get(r.parcel);
    if (!cats.has(r.category)) cats.set(r.category, { expenses: 0, approved: 0, pending: 0, rejected: 0 });
    const c = cats.get(r.category);
    c.expenses += 1;
    c[r.status] += Number(r.amount_pkr);
  }
  const out = [];
  for (const parcel of [...parcels.keys()].sort()) {
    const cats = parcels.get(parcel);
    const total = { expenses: 0, approved: 0, pending: 0, rejected: 0 };
    for (const category of [...cats.keys()].sort()) {
      const c = cats.get(category);
      for (const k of Object.keys(total)) total[k] += c[k];
      out.push({ parcel, category, expenses: c.expenses, approved: paisa(c.approved),
                 pending: paisa(c.pending), rejected: paisa(c.rejected) });
    }
    out.push({ parcel, category: 'All categories', expenses: total.expenses, approved: paisa(total.approved),
               pending: paisa(total.pending), rejected: paisa(total.rejected), bold: true });
  }
  return out;
}

const SUMMARY_HEADING = 'Summary by parcel and category';
const SUMMARY_COLUMNS = [
  { key: 'parcel', label: 'Parcel' },
  { key: 'category', label: 'Category' },
  { key: 'expenses', label: 'Expenses' },
  { key: 'approved', label: 'Approved (PKR)' },
  { key: 'pending', label: 'Pending (PKR)' },
  { key: 'rejected', label: 'Rejected (PKR)' },
];

/**
 * The export rows as CSV: the full transaction log, then - after a blank line - the
 * categorised summary per parcel. Every format is built from the same rows, so
 * they cannot disagree.
 */
function toCsv(rows) {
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
  if (rows.length) {
    lines.push('', csvCell(SUMMARY_HEADING), SUMMARY_COLUMNS.map((c) => csvCell(c.label)).join(','));
    for (const s of categorySummary(rows)) lines.push(SUMMARY_COLUMNS.map((c) => csvCell(s[c.key])).join(','));
  }
  return lines.join('\n');
}

/**
 * The PDF's columns: a page is narrower than a spreadsheet, so the reviewer and
 * review note stay in the CSV only. The rows themselves are the same.
 */
const PDF_COLUMNS = [
  { key: 'submitted_at', label: 'Submitted' },
  { key: 'parcel', label: 'Parcel' },
  { key: 'category', label: 'Category' },
  { key: 'amount_pkr', label: 'Amount (PKR)' },
  { key: 'status', label: 'Status' },
  { key: 'description', label: 'Description' },
  { key: 'vendor', label: 'Vendor' },
  { key: 'submitted_by', label: 'Submitted by' },
  { key: 'receipt', label: 'Receipt' },
];

/** Approved, pending and rejected totals of the export rows, to the paisa. */
function exportTotals(rows) {
  const totals = { approved: 0, pending: 0, rejected: 0 };
  for (const r of rows) totals[r.status] += Number(r.amount_pkr);
  // Summed in floating point; back to paisa so they match the database's SUM.
  for (const k of Object.keys(totals)) totals[k] = Math.round(totals[k] * 100) / 100;
  return totals;
}

const pkr = (n) => `PKR ${Number(n).toLocaleString('en-PK', { maximumFractionDigits: 2 })}`;

/**
 * The report as a file. CSV and PDF are built from the same rows, so the two
 * formats cannot disagree about what was spent.
 */
async function reportFile(rows, format, { scope, filters }) {
  const date = new Date().toISOString().slice(0, 10);
  if (format !== 'pdf') {
    return { filename: `cropsify-expenses-${date}.csv`, contentType: 'text/csv', content: toCsv(rows) };
  }
  const t = exportTotals(rows);
  const period = [
    filters.season ? `Season ${filters.season}` : null,
    filters.from || filters.to
      ? `${filters.from ? filters.from.slice(0, 10) : 'start'} to ${filters.to ? filters.to.slice(0, 10) : 'today'}`
      : null,
  ].filter(Boolean).join(' · ') || 'All dates';
  return {
    filename: `cropsify-expenses-${date}.pdf`,
    contentType: 'application/pdf',
    content: await toPdf({
      title: `Cropsify — expense report: ${scope}`,
      subtitle: [
        `${period} · ${rows.length} expense${rows.length === 1 ? '' : 's'}`,
        `Approved ${pkr(t.approved)} · Awaiting approval ${pkr(t.pending)} · Rejected ${pkr(t.rejected)}`,
        `Generated ${new Date().toISOString().slice(0, 16).replace('T', ' ')} UTC`
          + ' · long cells are shortened here; the CSV export has them in full',
      ],
      columns: PDF_COLUMNS,
      rows: rows.map((r) => ({ ...r, receipt: r.has_receipt ? 'yes' : 'no' })),
      sections: rows.length
        ? [{ heading: SUMMARY_HEADING, columns: SUMMARY_COLUMNS, rows: categorySummary(rows) }] : [],
    }),
  };
}

/** GET /finance/export — anyone who can read the parcel, as a CSV or a PDF. */
async function exportFile(userId, filters, format = 'csv') {
  let parcelIds = await accessibleParcelIds(userId);
  let scope = 'All parcels';
  if (filters.parcelId) {
    await assertParcelAccess(userId, filters.parcelId, 'read');
    parcelIds = [filters.parcelId];
  }
  const rows = await repo.exportRows(parcelIds, filters);
  if (filters.parcelId && rows.length) scope = rows[0].parcel;
  return reportFile(rows, format, { scope, filters });
}

/** How long the mail server gets before the request is answered with a failure. */
const EXPORT_EMAIL_TIMEOUT_MS = Number(process.env.EXPORT_EMAIL_TIMEOUT_MS || 20000);

/**
 * A receipt link that works from an email, where there is no Bearer token to
 * send. Signed for the landowner who asked for the report; see openMailedReceipt.
 */
function receiptLink(userId, attachmentId) {
  const base = (process.env.PUBLIC_URL || 'http://localhost:5000').replace(/\/+$/, '');
  return `${base}/api/v1/finance/receipts/${signAttachmentLink({ sub: userId, att: attachmentId })}`;
}

/**
 * Open a receipt from a mailed link. The link only says who asked for it; the
 * ordinary attachment rule runs again now, so a landowner who has since lost the
 * parcel — or a link for anything that is not a receipt — opens nothing.
 */
async function openMailedReceipt(token) {
  const gone = () => Object.assign(
    new Error('This receipt link has expired or is not valid. Email the report again from the app.'),
    { statusCode: 404 },
  );
  let claims;
  try {
    claims = verifyAttachmentLink(token);
  } catch {
    throw gone();
  }
  const attachmentService = require('../attachments/attachment.service');
  try {
    const attachment = await attachmentService.getForUser(claims.att, claims.sub);
    if (attachment.kind !== 'expense_receipt') throw gone();
  } catch {
    throw gone();
  }
  return attachmentService.openFileForUser(claims.att, claims.sub);
}

/**
 * Email the expense report to the landowner's own verified address (FR7.5).
 *
 * Owner-only: a report leaves the app, so a manager — who can read the ledger
 * in the app — cannot send it anywhere. Without a parcel filter it covers every
 * parcel the caller owns, never ones they merely manage.
 */
async function emailExport(userId, filters, format = 'csv') {
  let parcelIds;
  let scope = 'All your parcels';
  if (filters.parcelId) {
    await assertParcelAccess(userId, filters.parcelId, 'owner');
    parcelIds = [filters.parcelId];
    const parcel = await parcelRepo.findByIdAndOwner(filters.parcelId, userId);
    scope = parcel?.name || scope;
  } else {
    parcelIds = await ownedParcelIds(userId);
    if (!parcelIds.length) {
      throw Object.assign(new Error('Only the landowner can do that'), { statusCode: 403 });
    }
  }

  const user = await usersRepo.getProfile(userId);
  if (!user?.email || !user.is_verified) {
    throw invalid('Verify your email address before reports can be sent to it');
  }

  const rows = await repo.exportRows(parcelIds, filters);
  const totals = exportTotals(rows);
  const file = await reportFile(rows, format, { scope, filters });

  let timer;
  try {
    await Promise.race([
      mailer.sendFinanceReportEmail(user.email, {
        name: user.full_name,
        scope,
        season: filters.season || null,
        from: filters.from || null,
        to: filters.to || null,
        count: rows.length,
        approvedPkr: totals.approved,
        pendingPkr: totals.pending,
        rejectedPkr: totals.rejected,
        receipts: rows.filter((r) => r.receipt_attachment_id).map((r) => ({
          date: new Date(r.submitted_at).toISOString().slice(0, 10),
          parcel: r.parcel,
          category: r.category,
          amountPkr: Number(r.amount_pkr),
          url: receiptLink(userId, r.receipt_attachment_id),
        })),
        attachment: file,
      }),
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error('mail server did not answer in time')),
          EXPORT_EMAIL_TIMEOUT_MS);
      }),
    ]);
  } catch (err) {
    console.error('[finance] report email failed', err.message);
    throw Object.assign(new Error('The report could not be emailed. Try again in a moment.'),
      { statusCode: 502, expose: true });
  } finally {
    clearTimeout(timer);
  }

  return {
    sentTo: user.email,
    format: format === 'pdf' ? 'pdf' : 'csv',
    count: rows.length,
    approvedPkr: totals.approved,
    pendingPkr: totals.pending,
    rejectedPkr: totals.rejected,
  };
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
  cropCycles, recordSale, deleteSale,
  canSeeReceipt,
  createVendor, listVendors, deleteVendor, vendorExpenses,
  setBudget, updateBudget, listBudgets, setParcelBudget, liveBudget, currentSeason,
  submitExpense, listExpenses, getExpense, approveExpense, rejectExpense,
  summary, exportFile, emailExport, openMailedReceipt,
  DUPLICATE_WINDOW_DAYS, MIN_DESCRIPTION_LENGTH,
};
