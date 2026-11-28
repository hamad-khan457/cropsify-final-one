const { pipeline } = require('stream');
const service = require('./finance.service');
const { success } = require('../../utils/response.utils');

const listFilters = (req) => ({
  parcelId: req.query.parcelId,
  status: req.query.status,
  category: req.query.category,
  submittedBy: req.query.submittedBy,
  season: req.query.season,
  from: req.query.from,
  to: req.query.to,
  limit: Math.min(parseInt(req.query.limit, 10) || 50, 100),
  offset: parseInt(req.query.offset, 10) || 0,
});

// ── Expenses ────────────────────────────────────────────────────────────────

async function submitExpense(req, res, next) {
  try {
    const { expense, possibleDuplicate } = await service.submitExpense(req.user.sub, req.body);
    return success(res, { expense, possibleDuplicate },
      possibleDuplicate ? 'Expense submitted and flagged as a possible duplicate'
                        : 'Expense submitted', 201);
  } catch (err) { next(err); }
}

async function listExpenses(req, res, next) {
  try {
    const expenses = await service.listExpenses(req.user.sub, listFilters(req));
    return success(res, { expenses }, 'Expenses fetched');
  } catch (err) { next(err); }
}

async function getExpense(req, res, next) {
  try {
    return success(res, { expense: await service.getExpense(req.user.sub, req.params.id) });
  } catch (err) { next(err); }
}

async function approveExpense(req, res, next) {
  try {
    const expense = await service.approveExpense(req.user.sub, req.params.id, {
      confirm: req.body.confirm === true,
      note: req.body.note,
    });
    return success(res, { expense }, 'Expense approved');
  } catch (err) { next(err); }
}

async function rejectExpense(req, res, next) {
  try {
    const expense = await service.rejectExpense(req.user.sub, req.params.id,
      { reason: req.body.reason });
    return success(res, { expense }, 'Expense rejected');
  } catch (err) { next(err); }
}

// ── Budgets ─────────────────────────────────────────────────────────────────

async function setBudget(req, res, next) {
  try {
    const budget = await service.setBudget(req.user.sub, req.body);
    return success(res, { budget }, 'Budget set', 201);
  } catch (err) { next(err); }
}

async function updateBudget(req, res, next) {
  try {
    const budget = await service.updateBudget(req.user.sub, req.params.id, req.body);
    return success(res, { budget }, 'Budget updated');
  } catch (err) { next(err); }
}

async function listBudgets(req, res, next) {
  try {
    const budgets = await service.listBudgets(req.user.sub, { parcelId: req.query.parcelId });
    return success(res, { budgets }, 'Budgets fetched');
  } catch (err) { next(err); }
}

// ── Vendors ─────────────────────────────────────────────────────────────────

async function createVendor(req, res, next) {
  try {
    const vendor = await service.createVendor(req.user.sub, req.body);
    return success(res, { vendor }, 'Vendor added', 201);
  } catch (err) { next(err); }
}

async function listVendors(req, res, next) {
  try {
    return success(res, { vendors: await service.listVendors(req.user.sub) });
  } catch (err) { next(err); }
}

async function deleteVendor(req, res, next) {
  try {
    await service.deleteVendor(req.user.sub, req.params.id);
    return success(res, {}, 'Vendor removed');
  } catch (err) { next(err); }
}

async function cropCycles(req, res, next) {
  try {
    return success(res, await service.cropCycles(req.user.sub, { parcelId: req.query.parcelId }),
      'Crop cycles fetched');
  } catch (err) { next(err); }
}

async function recordSale(req, res, next) {
  try {
    const sale = await service.recordSale(req.user.sub, req.params.id, req.body);
    return success(res, { sale }, 'Sale recorded', 201);
  } catch (err) { next(err); }
}

async function deleteSale(req, res, next) {
  try {
    await service.deleteSale(req.user.sub, req.params.id);
    return success(res, {}, 'Sale removed');
  } catch (err) { next(err); }
}

async function vendorExpenses(req, res, next) {
  try {
    return success(res, await service.vendorExpenses(req.user.sub, req.params.id),
      'Vendor purchases fetched');
  } catch (err) { next(err); }
}

// ── Reporting ───────────────────────────────────────────────────────────────

async function summary(req, res, next) {
  try {
    return success(res, await service.summary(req.user.sub, listFilters(req)), 'Financial summary');
  } catch (err) { next(err); }
}

async function exportFile(req, res, next) {
  try {
    const file = await service.exportFile(req.user.sub, listFilters(req), req.query.format);
    res.type(file.contentType);
    res.setHeader('Content-Disposition', `attachment; filename="${file.filename}"`);
    return res.send(file.content);
  } catch (err) { next(err); }
}

async function emailExport(req, res, next) {
  try {
    const report = await service.emailExport(req.user.sub, listFilters(req), req.query.format);
    return success(res, report, `Report sent to ${report.sentTo}`);
  } catch (err) { next(err); }
}

/** A receipt opened from an emailed report — a browser, so no Bearer token. */
async function mailedReceipt(req, res, next) {
  try {
    const { attachment, stream, size } = await service.openMailedReceipt(req.params.token);
    res.type(attachment.mime_type);
    if (size != null) res.setHeader('Content-Length', size);
    res.setHeader(
      'Content-Disposition',
      `inline; filename="${String(attachment.original_name || 'receipt').replace(/["\r\n]/g, '')}"`,
    );
    return pipeline(stream, res, (err) => { if (err && !res.headersSent) next(err); });
  } catch (err) { next(err); }
}

module.exports = {
  cropCycles, recordSale, deleteSale,
  submitExpense, listExpenses, getExpense, approveExpense, rejectExpense,
  setBudget, updateBudget, listBudgets,
  createVendor, listVendors, deleteVendor, vendorExpenses,
  summary, exportFile, emailExport, mailedReceipt,
};
