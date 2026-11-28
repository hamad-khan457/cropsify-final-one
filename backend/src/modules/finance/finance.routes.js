const { Router } = require('express');
const controller = require('./finance.controller');
const v = require('./finance.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { idempotent } = require('../../middleware/idempotency.middleware');

const router = Router();

// A receipt link from an emailed report opens in a browser, which has no Bearer
// token. The signed link stands in for one, so this sits before authenticate.
router.get('/receipts/:token', controller.mailedReceipt);

router.use(authenticate);

// No role guards. Who may spend, approve and allocate is decided per parcel by
// parcel.access — submitting needs 'write', approving and budgeting need 'owner'.
// A role check would answer the wrong question: a landowner on one parcel is a
// stranger on another.

// ── Reporting. Declared first so 'summary' is never read as an expense id. ──
router.get('/summary',  v.listValidator, validate, controller.summary);
router.get('/export',   v.exportValidator, validate, controller.exportFile);
// Owner-only, decided in the service through parcel.access.
router.post('/export/email', v.exportValidator, validate, controller.emailExport);

// ── Crop cycles: profit and loss per seasonal plan (M7 FE-4) ────────────────
router.get('/crop-cycles',            v.cropCyclesValidator,    validate, controller.cropCycles);
router.post('/crop-cycles/:id/sales', v.saleValidator,          validate, controller.recordSale);
router.delete('/sales/:id',           v.idValidator('sale'),    validate, controller.deleteSale);

// ── Budgets (landowner allocates; anyone with access reads) ─────────────────
router.get('/budgets',       v.parcelQueryValidator,   validate, controller.listBudgets);
router.post('/budgets',      v.budgetValidator,        validate, controller.setBudget);
router.patch('/budgets/:id', v.updateBudgetValidator,  validate, controller.updateBudget);

// ── Vendors ─────────────────────────────────────────────────────────────────
router.get('/vendors',           controller.listVendors);
router.post('/vendors',          v.vendorValidator,        validate, controller.createVendor);
router.delete('/vendors/:id',    v.idValidator('vendor'),  validate, controller.deleteVendor);
router.get('/vendors/:id/expenses', v.idValidator('vendor'), validate, controller.vendorExpenses);

// ── Expenses ────────────────────────────────────────────────────────────────
router.get('/expenses',              v.listValidator,           validate, controller.listExpenses);
router.post('/expenses',             idempotent, v.submitExpenseValidator,  validate, controller.submitExpense);
router.get('/expenses/:id',          v.idValidator('expense'),  validate, controller.getExpense);
router.post('/expenses/:id/approve', v.approveValidator,        validate, controller.approveExpense);
router.post('/expenses/:id/reject',  v.rejectValidator,         validate, controller.rejectExpense);

module.exports = router;
