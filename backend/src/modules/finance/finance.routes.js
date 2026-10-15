const { Router } = require('express');
const controller = require('./finance.controller');
const v = require('./finance.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { idempotent } = require('../../middleware/idempotency.middleware');

const router = Router();

router.use(authenticate);

// No role guards. Who may spend, approve and allocate is decided per parcel by
// parcel.access — submitting needs 'write', approving and budgeting need 'owner'.
// A role check would answer the wrong question: a landowner on one parcel is a
// stranger on another.

// ── Reporting. Declared first so 'summary' is never read as an expense id. ──
router.get('/summary',  v.listValidator, validate, controller.summary);
router.get('/export',   v.listValidator, validate, controller.exportCsv);

// ── Budgets (landowner allocates; anyone with access reads) ─────────────────
router.get('/budgets',       v.parcelQueryValidator,   validate, controller.listBudgets);
router.post('/budgets',      v.budgetValidator,        validate, controller.setBudget);
router.patch('/budgets/:id', v.updateBudgetValidator,  validate, controller.updateBudget);

// ── Vendors ─────────────────────────────────────────────────────────────────
router.get('/vendors',           controller.listVendors);
router.post('/vendors',          v.vendorValidator,        validate, controller.createVendor);
router.delete('/vendors/:id',    v.idValidator('vendor'),  validate, controller.deleteVendor);

// ── Expenses ────────────────────────────────────────────────────────────────
router.get('/expenses',              v.listValidator,           validate, controller.listExpenses);
router.post('/expenses',             idempotent, v.submitExpenseValidator,  validate, controller.submitExpense);
router.get('/expenses/:id',          v.idValidator('expense'),  validate, controller.getExpense);
router.post('/expenses/:id/approve', v.approveValidator,        validate, controller.approveExpense);
router.post('/expenses/:id/reject',  v.rejectValidator,         validate, controller.rejectExpense);

module.exports = router;
