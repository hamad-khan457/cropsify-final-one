const { query } = require('../../config/database');

const EXPENSE_COLUMNS = `id, parcel_id, budget_id, submitted_by, category, amount_pkr,
       description, receipt_attachment_id, vendor_id, status, reviewed_by, reviewed_at,
       review_note, is_possible_duplicate, duplicate_of, delivered_on_time, submitted_at, updated_at,
       paid_by_submitter, reimbursed_at, reimbursed_method, reimbursement_transfer_id`;

const BUDGET_COLUMNS = `id, parcel_id, season, amount_pkr, alert_threshold_pct,
       created_by, is_active, created_at, updated_at`;

const prefixed = (cols, alias) => cols
  .split(/,\s*/).map((c) => c.trim()).filter(Boolean).map((c) => `${alias}.${c}`).join(', ');

// ---------------------------------------------------------------------------
// Vendors
// ---------------------------------------------------------------------------

async function createVendor(ownerId, { name, phone, paymentTerms, notes }) {
  const { rows } = await query(
    `INSERT INTO vendors (owner_id, name, phone, payment_terms, notes)
     VALUES ($1,$2,$3,$4,$5)
     RETURNING id, owner_id, name, phone, payment_terms, notes, is_active, created_at`,
    [ownerId, name, phone ?? null, paymentTerms ?? null, notes ?? null],
  );
  return rows[0];
}

/**
 * A landowner's vendors, with what has actually been bought from them (FR7.5).
 * Only approved spend counts — a pending claim is not yet a purchase.
 */
async function listVendors(ownerId) {
  const { rows } = await query(
    `SELECT v.id, v.owner_id, v.name, v.phone, v.payment_terms, v.notes, v.created_at,
            COALESCE(SUM(e.amount_pkr) FILTER (WHERE e.status = 'approved'), 0) AS total_spent,
            COUNT(e.id) FILTER (WHERE e.status = 'approved')::int AS purchase_count,
            MAX(e.submitted_at) FILTER (WHERE e.status = 'approved') AS last_purchase_at
     FROM vendors v
     LEFT JOIN expenses e ON e.vendor_id = v.id
     WHERE v.owner_id = $1 AND v.is_active
     GROUP BY v.id
     ORDER BY v.name`,
    [ownerId],
  );
  return rows;
}

async function findVendor(id) {
  const { rows } = await query('SELECT * FROM vendors WHERE id = $1 AND is_active', [id]);
  return rows[0] || null;
}

async function deactivateVendor(id, ownerId) {
  const { rows } = await query(
    `UPDATE vendors SET is_active = FALSE WHERE id = $1 AND owner_id = $2 AND is_active
     RETURNING id`,
    [id, ownerId],
  );
  return rows[0] || null;
}

// ---------------------------------------------------------------------------
// Budgets
// ---------------------------------------------------------------------------

async function createBudget({ parcelId, season, amountPkr, alertThresholdPct, createdBy }) {
  const { rows } = await query(
    `INSERT INTO budgets (parcel_id, season, amount_pkr, alert_threshold_pct, created_by)
     VALUES ($1,$2,$3,COALESCE($4,80),$5)
     RETURNING ${BUDGET_COLUMNS}`,
    [parcelId, season, amountPkr, alertThresholdPct ?? null, createdBy],
  );
  return rows[0];
}

async function updateBudget(id, { amountPkr, alertThresholdPct }) {
  const { rows } = await query(
    `UPDATE budgets SET
       amount_pkr          = COALESCE($2, amount_pkr),
       alert_threshold_pct = COALESCE($3, alert_threshold_pct),
       updated_at          = NOW()
     WHERE id = $1 AND is_active
     RETURNING ${BUDGET_COLUMNS}`,
    [id, amountPkr ?? null, alertThresholdPct ?? null],
  );
  return rows[0] || null;
}

async function findBudgetById(id) {
  const { rows } = await query(`SELECT ${BUDGET_COLUMNS} FROM budgets WHERE id = $1`, [id]);
  return rows[0] || null;
}

/** The live budget an expense on this parcel should be counted against. */
async function findActiveBudget(parcelId, season) {
  const { rows } = await query(
    `SELECT ${BUDGET_COLUMNS} FROM budgets
     WHERE parcel_id = $1 AND is_active AND ($2::text IS NULL OR season = $2)
     ORDER BY created_at DESC LIMIT 1`,
    [parcelId, season ?? null],
  );
  return rows[0] || null;
}

/**
 * Budgets with their utilisation summed from approved expenses.
 * Derived on read rather than kept as a column, so the number can never disagree
 * with the rows behind it.
 */
async function listBudgets(parcelIds, { parcelId } = {}) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT ${prefixed(BUDGET_COLUMNS, 'b')}, p.name AS parcel_name,
            COALESCE((SELECT SUM(e.amount_pkr) FROM expenses e
                      WHERE e.budget_id = b.id AND e.status = 'approved'), 0) AS spent_pkr,
            COALESCE((SELECT SUM(e.amount_pkr) FROM expenses e
                      WHERE e.budget_id = b.id AND e.status = 'pending'), 0) AS pending_pkr
     FROM budgets b
     JOIN parcels p ON p.id = b.parcel_id
     WHERE b.parcel_id = ANY($1::uuid[]) AND b.is_active
       AND ($2::uuid IS NULL OR b.parcel_id = $2)
     ORDER BY b.created_at DESC`,
    [parcelIds, parcelId ?? null],
  );
  return rows;
}

/** Approved spend against one budget. The single source for utilisation. */
async function budgetSpend(budgetId) {
  const { rows } = await query(
    `SELECT COALESCE(SUM(amount_pkr), 0) AS spent
     FROM expenses WHERE budget_id = $1 AND status = 'approved'`,
    [budgetId],
  );
  return Number(rows[0].spent);
}

// ---------------------------------------------------------------------------
// Expenses
// ---------------------------------------------------------------------------

async function createExpense({ parcelId, budgetId, submittedBy, category, amountPkr,
                               description, receiptAttachmentId, vendorId,
                               isPossibleDuplicate, duplicateOf, deliveredOnTime, paidBySubmitter = false }) {
  const { rows } = await query(
    `INSERT INTO expenses
       (parcel_id, budget_id, submitted_by, category, amount_pkr, description,
        receipt_attachment_id, vendor_id, is_possible_duplicate, duplicate_of, delivered_on_time,
        paid_by_submitter)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,COALESCE($9,FALSE),$10,$11,$12)
     RETURNING ${EXPENSE_COLUMNS}`,
    [parcelId, budgetId ?? null, submittedBy, category, amountPkr, description,
     receiptAttachmentId, vendorId ?? null, isPossibleDuplicate ?? null, duplicateOf ?? null,
     deliveredOnTime ?? null, paidBySubmitter],
  );
  return rows[0];
}

async function findExpenseById(id) {
  const { rows } = await query(`SELECT ${EXPENSE_COLUMNS} FROM expenses WHERE id = $1`, [id]);
  return rows[0] || null;
}

async function findExpenseDetailed(id) {
  const { rows } = await query(
    `SELECT ${prefixed(EXPENSE_COLUMNS, 'e')},
            p.name AS parcel_name,
            s.full_name AS submitted_by_name,
            r.full_name AS reviewed_by_name,
            v.name AS vendor_name,
            b.season AS budget_season
     FROM expenses e
     JOIN parcels p        ON p.id = e.parcel_id
     LEFT JOIN users s     ON s.id = e.submitted_by
     LEFT JOIN users r     ON r.id = e.reviewed_by
     LEFT JOIN vendors v   ON v.id = e.vendor_id
     LEFT JOIN budgets b   ON b.id = e.budget_id
     WHERE e.id = $1`,
    [id],
  );
  return rows[0] || null;
}

async function listExpenses(parcelIds, { parcelId, status, category, submittedBy,
                                         from, to, limit = 50, offset = 0 } = {}) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT ${prefixed(EXPENSE_COLUMNS, 'e')},
            p.name AS parcel_name, s.full_name AS submitted_by_name, v.name AS vendor_name
     FROM expenses e
     JOIN parcels p      ON p.id = e.parcel_id
     LEFT JOIN users s   ON s.id = e.submitted_by
     LEFT JOIN vendors v ON v.id = e.vendor_id
     WHERE e.parcel_id = ANY($1::uuid[])
       AND ($2::uuid IS NULL OR e.parcel_id = $2)
       AND ($3::text IS NULL OR e.status = $3)
       AND ($4::text IS NULL OR e.category = $4)
       AND ($5::uuid IS NULL OR e.submitted_by = $5)
       AND ($6::timestamptz IS NULL OR e.submitted_at >= $6)
       AND ($7::timestamptz IS NULL OR e.submitted_at <= $7)
     ORDER BY
       -- Pending first: the landowner's queue is the point of this screen.
       (e.status = 'pending') DESC, e.submitted_at DESC
     LIMIT $8 OFFSET $9`,
    [parcelIds, parcelId ?? null, status ?? null, category ?? null, submittedBy ?? null,
     from ?? null, to ?? null, limit, offset],
  );
  return rows;
}

/**
 * FR7.13 / ER23: a similar claim within the last few days.
 *
 * Matched on parcel, category and an exact amount. Deliberately narrow — a loose
 * match would flag every routine weekly labour payment and train the landowner to
 * click past the warning, which is worse than not warning at all.
 */
async function findPossibleDuplicate({ parcelId, category, amountPkr, windowDays }) {
  const { rows } = await query(
    `SELECT id, amount_pkr, submitted_at, status
     FROM expenses
     WHERE parcel_id = $1 AND category = $2 AND amount_pkr = $3
       AND status <> 'rejected'
       AND submitted_at > NOW() - ($4 || ' days')::interval
     ORDER BY submitted_at DESC LIMIT 1`,
    [parcelId, category, amountPkr, String(windowDays)],
  );
  return rows[0] || null;
}

/**
 * Review an expense. Compare-and-set on `status = 'pending'`, so two landowner
 * taps arriving together cannot both take effect and the loser is told.
 */
async function reviewExpense(id, nextStatus, { reviewerId, note }) {
  const { rows } = await query(
    `UPDATE expenses
     SET status = $2, reviewed_by = $3, reviewed_at = NOW(), review_note = $4, updated_at = NOW()
     WHERE id = $1 AND status = 'pending'
     RETURNING ${EXPENSE_COLUMNS}`,
    [id, nextStatus, reviewerId, note ?? null],
  );
  return rows[0] || null;
}

// ---------------------------------------------------------------------------
// Reporting
// ---------------------------------------------------------------------------

/** Totals and the category breakdown the donut chart needs (FR7.1, FR7.2). */
async function summary(parcelIds, { parcelId, season, from, to } = {}) {
  if (!parcelIds.length) return null;
  const params = [parcelIds, parcelId ?? null, from ?? null, to ?? null, season ?? null];

  const { rows: totals } = await query(
    `SELECT COALESCE(SUM(e.amount_pkr) FILTER (WHERE e.status = 'approved'), 0) AS approved_pkr,
            COALESCE(SUM(e.amount_pkr) FILTER (WHERE e.status = 'pending'), 0)  AS pending_pkr,
            COALESCE(SUM(e.amount_pkr) FILTER (WHERE e.status = 'rejected'), 0) AS rejected_pkr,
            COUNT(*) FILTER (WHERE e.status = 'pending')::int  AS pending_count,
            COUNT(*) FILTER (WHERE e.is_possible_duplicate AND e.status = 'pending')::int
              AS flagged_count
     FROM expenses e
     LEFT JOIN budgets b ON b.id = e.budget_id
     WHERE e.parcel_id = ANY($1::uuid[])
       AND ($2::uuid IS NULL OR e.parcel_id = $2)
       AND ($3::timestamptz IS NULL OR e.submitted_at >= $3)
       AND ($4::timestamptz IS NULL OR e.submitted_at <= $4)
       AND ($5::text IS NULL OR b.season = $5)`,
    params,
  );

  const { rows: byCategory } = await query(
    `SELECT e.category, COALESCE(SUM(e.amount_pkr), 0) AS amount_pkr, COUNT(*)::int AS count
     FROM expenses e
     LEFT JOIN budgets b ON b.id = e.budget_id
     WHERE e.parcel_id = ANY($1::uuid[]) AND e.status = 'approved'
       AND ($2::uuid IS NULL OR e.parcel_id = $2)
       AND ($3::timestamptz IS NULL OR e.submitted_at >= $3)
       AND ($4::timestamptz IS NULL OR e.submitted_at <= $4)
       AND ($5::text IS NULL OR b.season = $5)
     GROUP BY e.category
     ORDER BY amount_pkr DESC`,
    params,
  );

  return { totals: totals[0], byCategory };
}

/**
 * Flat rows for the export (FR7.5). Filtered exactly as `summary` is — parcel,
 * dates, and season through the expense's budget — so a report's totals always
 * match the figures the app showed for the same filters.
 */
async function exportRows(parcelIds, { parcelId, season, from, to } = {}) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT e.id, e.submitted_at, p.name AS parcel, e.category, e.amount_pkr, e.description,
            e.status, e.reviewed_at, e.review_note,
            s.full_name AS submitted_by, r.full_name AS reviewed_by,
            v.name AS vendor,
            e.receipt_attachment_id,
            (e.receipt_attachment_id IS NOT NULL) AS has_receipt
     FROM expenses e
     JOIN parcels p      ON p.id = e.parcel_id
     LEFT JOIN users s   ON s.id = e.submitted_by
     LEFT JOIN users r   ON r.id = e.reviewed_by
     LEFT JOIN vendors v ON v.id = e.vendor_id
     LEFT JOIN budgets b ON b.id = e.budget_id
     WHERE e.parcel_id = ANY($1::uuid[])
       AND ($2::uuid IS NULL OR e.parcel_id = $2)
       AND ($3::timestamptz IS NULL OR e.submitted_at >= $3)
       AND ($4::timestamptz IS NULL OR e.submitted_at <= $4)
       AND ($5::text IS NULL OR b.season = $5)
     ORDER BY e.submitted_at DESC`,
    [parcelIds, parcelId ?? null, from ?? null, to ?? null, season ?? null],
  );
  return rows;
}

/**
 * What was bought from one vendor, on the parcels the caller can see (FR7.5).
 * Approved only — a pending claim is not yet a purchase, as in `listVendors`.
 */
async function vendorPurchases(vendorId, parcelIds) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT e.id, e.parcel_id, p.name AS parcel_name, e.category, e.amount_pkr,
            e.description, e.submitted_at, e.reviewed_at
     FROM expenses e
     JOIN parcels p ON p.id = e.parcel_id
     WHERE e.vendor_id = $1 AND e.status = 'approved'
       AND e.parcel_id = ANY($2::uuid[])
     ORDER BY e.submitted_at DESC`,
    [vendorId, parcelIds],
  );
  return rows;
}

/** The same purchases grouped by category: the supplier's pricing history. */
async function vendorPriceHistory(vendorId, parcelIds) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT e.category,
            COUNT(*)::int        AS count,
            SUM(e.amount_pkr)    AS total_pkr,
            AVG(e.amount_pkr)    AS avg_pkr,
            MIN(e.amount_pkr)    AS min_pkr,
            MAX(e.amount_pkr)    AS max_pkr,
            MIN(e.submitted_at)  AS first_at,
            MAX(e.submitted_at)  AS last_at
     FROM expenses e
     WHERE e.vendor_id = $1 AND e.status = 'approved'
       AND e.parcel_id = ANY($2::uuid[])
     GROUP BY e.category
     ORDER BY total_pkr DESC`,
    [vendorId, parcelIds],
  );
  return rows;
}

/** What a manager's performance score needs from this module. */
async function managerExpenseStats(managerId, { parcelId } = {}) {
  const { rows } = await query(
    `SELECT COUNT(*)::int AS total,
            COUNT(*) FILTER (WHERE status = 'approved')::int AS approved,
            COUNT(*) FILTER (WHERE status = 'rejected')::int AS rejected,
            COUNT(*) FILTER (WHERE is_possible_duplicate)::int AS flagged
     FROM expenses
     WHERE submitted_by = $1 AND ($2::uuid IS NULL OR parcel_id = $2)`,
    [managerId, parcelId ?? null],
  );
  return rows[0];
}

/** Parcels of the expenses a receipt belongs to — who may see it follows from these. */
async function parcelsForReceipt(attachmentId) {
  const { rows } = await query(
    'SELECT DISTINCT parcel_id FROM expenses WHERE receipt_attachment_id = $1',
    [attachmentId],
  );
  return rows.map((r) => r.parcel_id);
}

// ---------------------------------------------------------------------------
// Crop cycles: profit and loss per seasonal plan (M7 FE-4)
// ---------------------------------------------------------------------------

/** Costs belong to a cycle from this many days before sowing to this many after harvest. */
const CYCLE_COST_DAYS_BEFORE = 30;
const CYCLE_COST_DAYS_AFTER = 15;

/**
 * Each seasonal plan on these parcels, newest first, with the projection it was
 * accepted on (the matching crop in its recommendation snapshot) and its recorded sales.
 */
async function cropCycles(parcelIds, parcelId = null) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT sp.id, sp.parcel_id, p.name AS parcel_name, sp.crop_id, sp.crop_name, sp.season,
            sp.sowing_date, sp.harvest_date, sp.area_acres, sp.status,
            proj.revenue AS projected_revenue_pkr, proj.cost AS projected_cost_pkr,
            (SELECT COALESCE(SUM(hs.amount_pkr), 0) FROM harvest_sales hs WHERE hs.plan_id = sp.id) AS sales_pkr,
            (SELECT COUNT(*)::int FROM harvest_sales hs WHERE hs.plan_id = sp.id) AS sales_count
       FROM seasonal_plans sp
       JOIN parcels p ON p.id = sp.parcel_id
       LEFT JOIN LATERAL (
         SELECT (rec->'economics'->'parcel'->>'gross_revenue_pkr')::numeric AS revenue,
                (rec->'economics'->'parcel'->>'input_cost_pkr')::numeric AS cost
           FROM crop_recommendations cr,
                jsonb_array_elements(cr.result->'recommendations') rec
          WHERE cr.id = sp.recommendation_id AND rec->>'crop_id' = sp.crop_id
          LIMIT 1
       ) proj ON TRUE
      WHERE sp.parcel_id = ANY($1::uuid[]) AND ($2::uuid IS NULL OR sp.parcel_id = $2)
      ORDER BY sp.sowing_date DESC, sp.created_at DESC`,
    [parcelIds, parcelId],
  );
  return rows;
}

/** Approved spending inside each plan's window, by category (Pakistan dates). */
async function cycleCosts(planIds) {
  if (!planIds.length) return [];
  const { rows } = await query(
    `SELECT sp.id AS plan_id, e.category, SUM(e.amount_pkr) AS amount_pkr, COUNT(*)::int AS count
       FROM seasonal_plans sp
       JOIN expenses e ON e.parcel_id = sp.parcel_id AND e.status = 'approved'
        AND (e.submitted_at AT TIME ZONE 'Asia/Karachi')::date
            BETWEEN sp.sowing_date - $2::int AND sp.harvest_date + $3::int
      WHERE sp.id = ANY($1::uuid[])
      GROUP BY sp.id, e.category
      ORDER BY sp.id, SUM(e.amount_pkr) DESC`,
    [planIds, CYCLE_COST_DAYS_BEFORE, CYCLE_COST_DAYS_AFTER],
  );
  return rows;
}

const SALE_COLUMNS = `id, plan_id, parcel_id, recorded_by, quantity_40kg, price_pkr_per_40kg,
       amount_pkr, buyer, sold_on, created_at`;

async function salesForPlans(planIds) {
  if (!planIds.length) return [];
  const { rows } = await query(
    `SELECT ${SALE_COLUMNS} FROM harvest_sales WHERE plan_id = ANY($1::uuid[])
      ORDER BY sold_on DESC, created_at DESC`,
    [planIds],
  );
  return rows;
}

async function findPlanForSale(planId) {
  const { rows } = await query(
    'SELECT id, parcel_id, crop_name, sowing_date, status FROM seasonal_plans WHERE id = $1',
    [planId],
  );
  return rows[0] || null;
}

async function insertSale({ planId, parcelId, recordedBy, quantity40kg, pricePerKg40, amountPkr,
                           buyer, soldOn }) {
  const { rows } = await query(
    `INSERT INTO harvest_sales
       (plan_id, parcel_id, recorded_by, quantity_40kg, price_pkr_per_40kg, amount_pkr, buyer, sold_on)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8)
     RETURNING ${SALE_COLUMNS}`,
    [planId, parcelId, recordedBy, quantity40kg, pricePerKg40, amountPkr, buyer || null, soldOn],
  );
  return rows[0];
}

async function findSale(id) {
  const { rows } = await query(`SELECT ${SALE_COLUMNS} FROM harvest_sales WHERE id = $1`, [id]);
  return rows[0] || null;
}

async function deleteSale(id) {
  const { rowCount } = await query('DELETE FROM harvest_sales WHERE id = $1', [id]);
  return rowCount === 1;
}

/** Approved spending per parcel over the last 12 months, with its measured area. */
async function parcelCostComparison(parcelIds) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT p.id AS parcel_id, p.name AS parcel_name, p.area_acres,
            COALESCE(SUM(e.amount_pkr) FILTER (WHERE e.status = 'approved'), 0) AS cost_pkr
       FROM parcels p
       LEFT JOIN expenses e ON e.parcel_id = p.id AND e.submitted_at >= NOW() - INTERVAL '12 months'
      WHERE p.id = ANY($1::uuid[]) AND p.is_active
      GROUP BY p.id, p.name, p.area_acres
      ORDER BY p.name`,
    [parcelIds],
  );
  return rows;
}

/** Every expense naming this vendor, in any status, for its record (M7 FE-5). */
async function vendorRecordStats(vendorId, parcelIds) {
  if (!parcelIds.length) return null;
  const { rows } = await query(
    `SELECT COUNT(*)::int AS total,
            COUNT(*) FILTER (WHERE status = 'rejected')::int AS rejected,
            COUNT(*) FILTER (WHERE is_possible_duplicate)::int AS duplicates,
            COUNT(*) FILTER (WHERE delivered_on_time IS NOT NULL)::int AS delivery_answered,
            COUNT(*) FILTER (WHERE delivered_on_time)::int AS delivered_on_time
       FROM expenses
      WHERE vendor_id = $1 AND parcel_id = ANY($2::uuid[])`,
    [vendorId, parcelIds],
  );
  return rows[0];
}

module.exports = {
  cropCycles, cycleCosts, salesForPlans, findPlanForSale, insertSale, findSale, deleteSale,
  parcelCostComparison, vendorRecordStats, CYCLE_COST_DAYS_BEFORE, CYCLE_COST_DAYS_AFTER,
  parcelsForReceipt,
  createVendor, listVendors, findVendor, deactivateVendor,
  createBudget, updateBudget, findBudgetById, findActiveBudget, listBudgets, budgetSpend,
  createExpense, findExpenseById, findExpenseDetailed, listExpenses,
  findPossibleDuplicate, reviewExpense,
  summary, exportRows, vendorPurchases, vendorPriceHistory, managerExpenseStats,
  EXPENSE_COLUMNS, BUDGET_COLUMNS,
};
