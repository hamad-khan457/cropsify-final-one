/**
 * Manager salary (FR4 — appointment and supervision, extended to pay).
 *
 * The rules, all enforced here and none trusted from a client:
 *   - The salary of a new assignment is the admin scale's band for the parcel's
 *     *measured* area (PostGIS), unless the landowner states one.
 *   - The landowner may propose a change, with a reason; it takes effect only
 *     when the manager accepts, from that day. Earlier days stay at the salary
 *     that was in force then. (A new scale still moves scale-following salaries
 *     directly — that is the admin's published policy.)
 *   - Earned, paid and owed are computed on every read (manager.pay.repository).
 *   - A payment may not exceed what is owed, and a recorded payment is voided
 *     with a reason, never deleted.
 *   - A manager who is owed money cannot be removed or replaced; "settle"
 *     records the final payment and removes them in one transaction.
 *   - "Owed" includes approved expenses the manager paid from their own pocket
 *     (payouts module). Paying through Cropsify is payouts/transfers.service;
 *     the offline paths here first close any checkout still open, so one sum is
 *     never paid twice.
 */
const repo = require('./manager.pay.repository');
const { query, transaction } = require('../../config/database');
const notifications = require('../notifications/notification.service');

// Lazily: payouts/transfers.service requires this module back.
const transfers = () => require('../payouts/transfers.service');

const pkr = (n) => `Rs ${Math.round(Number(n)).toLocaleString('en-US')}`;

function httpError(statusCode, message, extra = {}) {
  return Object.assign(new Error(message), { statusCode, ...extra });
}

function invalid(field, message) {
  return httpError(422, message, { errors: [{ field, message }] });
}

const notFound = () => httpError(404, 'Assignment not found');

/** Today in Pakistan, as YYYY-MM-DD. */
function karachiToday(now = new Date()) {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Karachi' }).format(now);
}

// ---------------------------------------------------------------------------
// The scale
// ---------------------------------------------------------------------------

/**
 * Bands must start at 0 acres, follow on without gaps or overlaps, and end open
 * (max_acres null), so every parcel area falls in exactly one band.
 */
function validateBands(bands) {
  if (!Array.isArray(bands) || bands.length === 0) {
    throw invalid('bands', 'Add at least one area band');
  }
  const clean = bands.map((b, i) => {
    const min = Number(b.min_acres);
    const max = b.max_acres === null || b.max_acres === undefined || b.max_acres === ''
      ? null : Number(b.max_acres);
    const salary = Number(b.monthly_salary_pkr);
    if (!Number.isFinite(min) || min < 0) throw invalid('bands', `Band ${i + 1}: the lower bound must be 0 or more`);
    if (max !== null && (!Number.isFinite(max) || max <= min)) {
      throw invalid('bands', `Band ${i + 1}: the upper bound must be above ${min} acres`);
    }
    if (!Number.isFinite(salary) || salary <= 0) throw invalid('bands', `Band ${i + 1}: enter a monthly salary`);
    return { min_acres: min, max_acres: max, monthly_salary_pkr: Math.round(salary) };
  });
  if (clean[0].min_acres !== 0) throw invalid('bands', 'The first band must start at 0 acres');
  for (let i = 1; i < clean.length; i += 1) {
    if (clean[i - 1].max_acres !== clean[i].min_acres) {
      throw invalid('bands', `Band ${i + 1} must start where band ${i} ends (${clean[i - 1].max_acres} acres)`);
    }
  }
  if (clean[clean.length - 1].max_acres !== null) {
    throw invalid('bands', 'The last band must have no upper limit, so every parcel is covered');
  }
  return clean;
}

/** The band an area falls in: min ≤ area < max. Null when there is no area. */
function bandFor(bands, areaAcres) {
  if (areaAcres === null || areaAcres === undefined || !bands) return null;
  const area = Number(areaAcres);
  return bands.find((b) => area >= Number(b.min_acres)
    && (b.max_acres === null || area < Number(b.max_acres))) || null;
}

/** What the scale says a parcel's manager earns: { monthlySalaryPkr, areaAcres, band, scaleId } or null. */
async function scaleSalaryFor(areaAcres, client) {
  const scale = await repo.currentScale(client);
  const band = scale ? bandFor(scale.bands, areaAcres) : null;
  if (!band) return null;
  return { monthlySalaryPkr: band.monthly_salary_pkr, areaAcres: Number(areaAcres), band, scaleId: scale.id };
}

async function getScale() {
  const history = await repo.listScales();
  return { current: history[0] || null, history };
}

/**
 * Publish a new version of the scale. Live assignments still on the scale move
 * to their new band from today; ones a landowner set by hand are left alone.
 */
async function publishScale(adminId, { bands, note }) {
  const clean = validateBands(bands);
  if (!note || !String(note).trim()) throw invalid('note', 'Say why the scale is changing');

  const { scale, changed } = await transaction(async (client) => {
    const inserted = await repo.insertScale(client, { bands: clean, createdBy: adminId, note: String(note).trim() });
    const moved = [];
    for (const a of await repo.scaleFollowingAssignments(client)) {
      const band = bandFor(clean, a.area_acres);
      if (!band || Number(a.current_salary) === band.monthly_salary_pkr) continue;
      await repo.insertRate(client, {
        assignmentId: a.assignment_id, monthlySalaryPkr: band.monthly_salary_pkr, basis: 'scale',
        areaAcres: a.area_acres, scaleId: inserted.id, setBy: adminId,
        reason: `Salary scale updated: ${String(note).trim()}`,
      });
      moved.push({ ...a, salary: band.monthly_salary_pkr });
    }
    return { scale: inserted, changed: moved };
  });

  await Promise.all(changed.map((a) => notifications.notify(a.manager_id, 'salary_changed', {
    title: `Your salary for ${a.parcel_name} is now ${pkr(a.salary)} a month`,
    body: 'The salary scale was updated. The new amount applies from today.',
    entityType: 'parcel', entityId: a.parcel_id,
  })));
  return { scale, reratedAssignments: changed.length };
}

/** For the assign sheet: what the scale suggests for one of the caller's parcels. */
async function suggestion(userId, parcelId) {
  const { assertParcelAccess } = require('../parcels/parcel.access');
  await assertParcelAccess(userId, parcelId, 'owner');
  const { rows } = await query('SELECT area_acres FROM parcels WHERE id = $1', [parcelId]);
  const area = rows[0]?.area_acres ?? null;
  const fromScale = await scaleSalaryFor(area);
  return {
    parcelId,
    areaAcres: area === null ? null : Number(area),
    monthlySalaryPkr: fromScale?.monthlySalaryPkr ?? null,
    band: fromScale?.band ?? null,
    reason: fromScale ? null
      : area === null ? 'The parcel has no measured area yet — draw its boundary, or enter a salary.'
        : 'No salary scale has been published yet — enter a salary.',
  };
}

// ---------------------------------------------------------------------------
// Hooks the assignment code runs inside its own transaction
// ---------------------------------------------------------------------------

/**
 * Give a new assignment its first salary. A stated salary wins; otherwise the
 * scale's band for the measured area; otherwise none yet ("No salary set").
 */
async function startSalary(client, assignment, { monthlySalaryPkr, setBy, reason } = {}) {
  if (monthlySalaryPkr !== null && monthlySalaryPkr !== undefined && monthlySalaryPkr !== '') {
    return repo.insertRate(client, {
      assignmentId: assignment.id, monthlySalaryPkr: Number(monthlySalaryPkr), basis: 'landowner',
      setBy, reason: reason || 'Agreed when the manager was assigned',
      effectiveFrom: await startDay(client, assignment.id),
    });
  }
  const { rows } = await client.query('SELECT area_acres FROM parcels WHERE id = $1', [assignment.parcel_id]);
  const fromScale = await scaleSalaryFor(rows[0]?.area_acres ?? null, client);
  if (!fromScale) return null;
  return repo.insertRate(client, {
    assignmentId: assignment.id, monthlySalaryPkr: fromScale.monthlySalaryPkr, basis: 'scale',
    areaAcres: fromScale.areaAcres, scaleId: fromScale.scaleId, setBy,
    effectiveFrom: await startDay(client, assignment.id),
  });
}

async function startDay(client, assignmentId) {
  const { rows } = await client.query(
    `SELECT to_char((assigned_at AT TIME ZONE 'Asia/Karachi')::date, 'YYYY-MM-DD') AS d
     FROM parcel_managers WHERE id = $1`,
    [assignmentId],
  );
  return rows[0].d;
}

/** Throws 409 UNPAID_SALARY when the assignment still owes its manager money. */
async function assertSettled(client, assignment) {
  const { owed } = await repo.balance(assignment.id, client);
  const reimbursement = await transfers().reimbursementsOwed(client, assignment.parcel_id, assignment.manager_id);
  const total = Math.round((owed + reimbursement) * 100) / 100;
  if (total > 0) {
    const name = assignment.manager_name || 'This manager';
    throw httpError(409,
      `${name} is still owed ${pkr(total)}. Pay them first — "Pay & remove" settles and removes in one step.`,
      { details: { code: 'UNPAID_SALARY', owedPkr: total, salaryPkr: owed, reimbursementPkr: reimbursement,
        assignmentId: assignment.id } });
  }
}

// ---------------------------------------------------------------------------
// Reads
// ---------------------------------------------------------------------------

/** The assignment, if the caller is its landowner or its manager — else 404. */
async function loadVisible(userId, assignmentId, client) {
  const a = await repo.assignmentForPay(assignmentId, client);
  if (!a || (a.owner_id !== userId && a.manager_id !== userId)) throw notFound();
  return a;
}

/** The landowner of the assignment's parcel, or an error (403 for its manager, 404 for anyone else). */
async function loadOwned(userId, assignmentId, client, opts) {
  const a = await repo.assignmentForPay(assignmentId, client, opts);
  if (!a || (a.owner_id !== userId && a.manager_id !== userId)) throw notFound();
  if (a.owner_id !== userId) throw httpError(403, 'Only the landowner can do that');
  return a;
}

async function payView(a, { forOwner }) {
  const [rates, payments, bal, pending, lastClosed] = await Promise.all([
    repo.listRates(a.id), repo.listPayments(a.id), repo.balance(a.id),
    repo.pendingProposal(a.id), repo.lastClosedProposal(a.id),
  ]);
  const current = rates[0] || null;
  const extras = await transfers().payExtras(a);
  return {
    assignment: {
      id: a.id, parcelId: a.parcel_id, parcelName: a.parcel_name, managerId: a.manager_id,
      managerName: a.manager_name, managerPhone: a.manager_phone, isActive: a.is_active,
      assignedAt: a.assigned_at, revokedAt: a.revoked_at,
      areaAcres: a.area_acres === null ? null : Number(a.area_acres),
    },
    salary: current && {
      monthlyPkr: Number(current.monthly_salary_pkr), basis: current.basis,
      effectiveFrom: current.effective_from, reason: current.reason,
    },
    // A salary change the landowner proposed and the manager has not answered.
    salaryProposal: a.is_active ? presentProposal(pending) : null,
    // The last one answered or withdrawn, so "declined" is not silent.
    lastSalaryProposal: presentProposal(lastClosed),
    // What the scale would pay now — the landowner's reference when adjusting.
    suggested: forOwner ? await scaleSalaryFor(a.area_acres) : undefined,
    earnedPkr: bal.earned,
    paidPkr: bal.paid,
    owedPkr: bal.owed,
    months: bal.months.map((m) => ({
      month: m.month, days: m.days, salariedDays: m.salaried_days, earnedPkr: Number(m.earned_pkr),
    })),
    rates,
    payments,
    // Approved expenses paid from the manager's own pocket, and the total owed.
    reimbursements: extras.reimbursements,
    totalOwedPkr: round(bal.owed + extras.reimbursements.owedPkr),
    // Payments through Cropsify, newest first, and where the money goes.
    transfers: extras.transfers,
    payoutAccount: extras.payoutAccount,
    inAppPayments: extras.inAppPayments,
    rule: 'A day is paid once it is over: earned runs from the assignment date up to yesterday.',
  };
}

async function getPay(userId, assignmentId) {
  const a = await loadVisible(userId, assignmentId);
  return payView(a, { forOwner: a.owner_id === userId });
}

async function myPay(managerId) {
  const ids = await repo.assignmentsOfManager(managerId);
  const views = [];
  for (const id of ids) {
    views.push(await payView(await repo.assignmentForPay(id), { forOwner: false }));
  }
  return {
    assignments: views,
    totals: {
      earnedPkr: round(views.reduce((s, v) => s + v.earnedPkr, 0)),
      paidPkr: round(views.reduce((s, v) => s + v.paidPkr, 0)),
      owedPkr: round(views.reduce((s, v) => s + v.owedPkr, 0)),
      reimbursementOwedPkr: round(views.reduce((s, v) => s + v.reimbursements.owedPkr, 0)),
      totalOwedPkr: round(views.reduce((s, v) => s + v.totalOwedPkr, 0)),
    },
    payoutAccount: (await require('../payouts/payout.accounts.service').getMine(managerId)).account,
  };
}

const round = (n) => Math.round(n * 100) / 100;

// ---------------------------------------------------------------------------
// Writes (landowner)
// ---------------------------------------------------------------------------

/**
 * Propose a new salary, with a reason — or a return to the scale. Nothing
 * changes until the manager accepts; the new salary then applies from the day
 * they accept. A new proposal replaces one still pending.
 */
async function proposeSalary(userId, assignmentId, { monthlySalaryPkr, reason, followScale = false }) {
  const proposal = await transaction(async (client) => {
    const a = await loadOwned(userId, assignmentId, client, { lock: true });
    if (!a.is_active) throw httpError(409, 'This manager no longer manages the parcel');
    let draft;
    if (followScale) {
      const fromScale = await scaleSalaryFor(a.area_acres, client);
      if (!fromScale) throw invalid('followScale', 'The scale has no salary for this parcel (no measured area, or no scale published)');
      draft = {
        monthlySalaryPkr: fromScale.monthlySalaryPkr, basis: 'scale', areaAcres: fromScale.areaAcres,
        scaleId: fromScale.scaleId, reason: reason || 'Returned to the salary scale',
      };
    } else {
      draft = {
        monthlySalaryPkr: Math.round(Number(monthlySalaryPkr) * 100) / 100, basis: 'landowner',
        areaAcres: a.area_acres, reason,
      };
    }
    const current = (await repo.listRates(a.id, client))[0];
    if (current && Number(current.monthly_salary_pkr) === draft.monthlySalaryPkr && current.basis === draft.basis) {
      throw invalid(followScale ? 'followScale' : 'monthlySalaryPkr', `That is already their salary (${pkr(draft.monthlySalaryPkr)}).`);
    }
    const open = await repo.pendingProposal(a.id, client, { lock: true });
    if (open) await repo.closeProposal(client, open.id, { status: 'withdrawn', responseNote: 'Replaced by a new proposal' });
    return repo.insertProposal(client, { ...draft, assignmentId: a.id, proposedBy: userId });
  });

  const a = await repo.assignmentForPay(assignmentId);
  await notifications.notify(a.manager_id, 'salary_change_proposed', {
    title: `New salary offered for ${a.parcel_name}: ${pkr(proposal.monthly_salary_pkr)} a month`,
    body: `${proposal.reason ? `${proposal.reason}. ` : ''}Open My pay to accept or decline it.`,
    entityType: 'parcel', entityId: a.parcel_id,
  });
  return presentProposal(proposal);
}

/** The landowner takes back a proposal the manager has not answered yet. */
async function withdrawSalaryProposal(userId, assignmentId) {
  const closed = await transaction(async (client) => {
    const a = await loadOwned(userId, assignmentId, client, { lock: true });
    const open = await repo.pendingProposal(a.id, client, { lock: true });
    if (!open) throw httpError(404, 'There is no salary change waiting for an answer');
    return repo.closeProposal(client, open.id, { status: 'withdrawn' });
  });
  const a = await repo.assignmentForPay(assignmentId);
  await notifications.notify(a.manager_id, 'salary_change_withdrawn', {
    title: `The salary offer for ${a.parcel_name} was withdrawn`,
    body: 'Your salary stays as it was.',
    entityType: 'parcel', entityId: a.parcel_id,
  });
  return presentProposal(closed);
}

/** The manager of the assignment, or an error (403 for its landowner, 404 for anyone else). */
async function loadManaged(userId, assignmentId, client, opts) {
  const a = await repo.assignmentForPay(assignmentId, client, opts);
  if (!a || (a.owner_id !== userId && a.manager_id !== userId)) throw notFound();
  if (a.manager_id !== userId) throw httpError(403, 'Only the manager can answer a salary offer');
  return a;
}

/**
 * The manager answers the pending proposal. Accepting writes the rate, in
 * force from today; declining leaves the salary as it was.
 */
async function answerSalaryProposal(userId, assignmentId, { accept, note }) {
  const result = await transaction(async (client) => {
    const a = await loadManaged(userId, assignmentId, client, { lock: true });
    if (!a.is_active) throw httpError(409, 'You no longer manage this parcel');
    const open = await repo.pendingProposal(a.id, client, { lock: true });
    if (!open) throw httpError(404, 'There is no salary offer waiting for you');
    let rate = null;
    if (accept) {
      rate = await repo.insertRate(client, {
        assignmentId: a.id, monthlySalaryPkr: Number(open.monthly_salary_pkr), basis: open.basis,
        areaAcres: open.area_acres, scaleId: open.scale_id, setBy: open.proposed_by,
        reason: open.reason || (open.basis === 'scale' ? 'Returned to the salary scale' : 'Agreed salary change'),
      });
    }
    const closed = await repo.closeProposal(client, open.id, {
      status: accept ? 'accepted' : 'declined', responseNote: note ? String(note).trim() || null : null,
      rateId: rate?.id,
    });
    return { a, closed, rate };
  });

  const { a, closed } = result;
  await notifications.notify(a.owner_id, accept ? 'salary_change_accepted' : 'salary_change_declined', {
    title: accept
      ? `${a.manager_name} accepted ${pkr(closed.monthly_salary_pkr)} a month for ${a.parcel_name}`
      : `${a.manager_name} declined the salary change for ${a.parcel_name}`,
    body: accept ? 'The new salary applies from today.'
      : closed.response_note ? `"${closed.response_note}" — the salary stays as it was.` : 'The salary stays as it was.',
    entityType: 'parcel', entityId: a.parcel_id,
  });
  return { proposal: presentProposal(closed), rate: result.rate };
}

function presentProposal(p) {
  if (!p) return null;
  return {
    id: p.id, monthlyPkr: Number(p.monthly_salary_pkr), basis: p.basis, reason: p.reason,
    status: p.status, createdAt: p.created_at, respondedAt: p.responded_at, responseNote: p.response_note,
  };
}

/** A receipt must be the landowner's own upload, of the salary-receipt kind. */
async function checkReceipt(client, userId, attachmentId) {
  if (!attachmentId) return;
  const { rows } = await client.query(
    'SELECT uploaded_by, kind FROM attachments WHERE id = $1', [attachmentId],
  );
  if (!rows[0] || rows[0].uploaded_by !== userId || rows[0].kind !== 'salary_receipt') {
    throw invalid('receiptAttachmentId', 'Upload the receipt again — that file is not a salary receipt of yours');
  }
}

function checkPaidOn(paidOn, startDayIso) {
  if (!paidOn) return;
  const day = String(paidOn).slice(0, 10);
  if (day > karachiToday()) throw invalid('paidOn', 'A payment cannot be dated in the future');
  if (startDayIso && day < startDayIso) throw invalid('paidOn', 'That is before they started on this parcel');
}

const isoDay = (d) => (d instanceof Date ? d.toISOString().slice(0, 10) : String(d).slice(0, 10));

async function recordPayment(userId, assignmentId, body) {
  await assertOwner(userId, assignmentId);
  await transfers().closeOpenCheckouts(assignmentId, 'Replaced: a payment was recorded outside the app');
  const payment = await transaction(async (client) => {
    const a = await loadOwned(userId, assignmentId, client, { lock: true });
    checkPaidOn(body.paidOn, isoDay(a.start_day));
    await checkReceipt(client, userId, body.receiptAttachmentId);
    const { owed } = await repo.balance(a.id, client);
    const amount = Math.round(Number(body.amountPkr) * 100) / 100;
    if (owed <= 0) throw invalid('amountPkr', 'Nothing is owed right now — salary is earned day by day.');
    if (amount > owed) throw invalid('amountPkr', `Only ${pkr(owed)} is owed so far. Advance payments are not recorded.`);
    return repo.insertPayment(client, {
      assignmentId: a.id, parcelId: a.parcel_id, managerId: a.manager_id, amountPkr: amount,
      paidOn: body.paidOn, method: body.method, note: body.note,
      receiptAttachmentId: body.receiptAttachmentId, recordedBy: userId,
    });
  });
  await notifySalaryPaid(payment);
  return payment;
}

async function voidPayment(userId, assignmentId, paymentId, { reason }) {
  return transaction(async (client) => {
    await loadOwned(userId, assignmentId, client, { lock: true });
    const p = await repo.findPayment(paymentId, client, { lock: true });
    if (!p || p.assignment_id !== assignmentId) throw httpError(404, 'Payment not found');
    if (p.voided_at) throw httpError(409, 'That payment is already voided');
    if (p.transfer_id) {
      throw httpError(409, 'This was paid through Cropsify and the money has moved — it cannot be voided. '
        + 'Contact Cropsify support if something is wrong.');
    }
    return repo.voidPayment(client, paymentId, { voidedBy: userId, reason });
  });
}

/** Remove a manager who is owed nothing. Used by DELETE /managers/assignments/:id. */
async function revokeIfSettled(userId, assignmentId) {
  await assertOwner(userId, assignmentId);
  await transfers().closeOpenCheckouts(assignmentId, 'Replaced: the manager was removed');
  return transaction(async (client) => {
    const a = await loadOwned(userId, assignmentId, client, { lock: true });
    if (!a.is_active) throw notFound();
    await assertSettled(client, a);
    return repo.revoke(client, a.id);
  });
}

/** Pay what is owed and remove the manager, in one transaction. */
async function settle(userId, assignmentId, body = {}) {
  await assertOwner(userId, assignmentId);
  await transfers().closeOpenCheckouts(assignmentId, 'Replaced: settled outside the app');
  const result = await transaction(async (client) => {
    const a = await loadOwned(userId, assignmentId, client, { lock: true });
    if (!a.is_active) throw httpError(409, 'This manager no longer manages the parcel');
    checkPaidOn(body.paidOn, isoDay(a.start_day));
    await checkReceipt(client, userId, body.receiptAttachmentId);
    const { owed } = await repo.balance(a.id, client);
    const payment = owed > 0
      ? await repo.insertPayment(client, {
        assignmentId: a.id, parcelId: a.parcel_id, managerId: a.manager_id, amountPkr: owed,
        paidOn: body.paidOn, method: body.method || 'cash',
        note: body.note || 'Final settlement on leaving the parcel',
        receiptAttachmentId: body.receiptAttachmentId, isSettlement: true, recordedBy: userId,
      })
      : null;
    // Own-pocket expenses are repaid in the same settlement, the same way.
    const reimbursedPkr = await transfers().markReimbursedOffline(
      client, a.parcel_id, a.manager_id, OFFLINE_METHODS.has(body.method) ? body.method : 'cash');
    const revoked = await repo.revoke(client, a.id);
    return { assignment: revoked, payment, reimbursedPkr, managerId: a.manager_id, parcelName: a.parcel_name,
             parcelId: a.parcel_id };
  });
  if (result.payment) await notifySalaryPaid(result.payment);
  const total = Number(result.payment?.amount_pkr || 0) + result.reimbursedPkr;
  await notifications.notify(result.managerId, 'manager_unassigned', {
    title: `You no longer manage ${result.parcelName}`,
    body: total > 0 ? `Your account was settled: ${pkr(total)}.` : 'Nothing was owed.',
    entityType: 'parcel', entityId: result.parcelId,
  });
  return { assignment: result.assignment, payment: result.payment, reimbursedPkr: result.reimbursedPkr };
}

const OFFLINE_METHODS = new Set(['cash', 'bank', 'mobile_wallet', 'other']);

// ---------------------------------------------------------------------------
// For payouts/transfers.service: paying through Cropsify uses the same rules
// ---------------------------------------------------------------------------

/** 404 unless the caller is this assignment's landowner (403 for its manager). */
async function assertOwner(userId, assignmentId) {
  await loadOwned(userId, assignmentId);
}

/** The landowner's assignment, row-locked for the caller's transaction. */
function lockOwnedAssignment(client, userId, assignmentId) {
  return loadOwned(userId, assignmentId, client, { lock: true });
}

async function owedSalary(client, assignmentId) {
  return (await repo.balance(assignmentId, client)).owed;
}

/** Salary the landowner paid through Cropsify, recorded once Safepay confirmed it. */
function recordTransferPayment(client, { assignmentId, parcelId, managerId, amountPkr, isSettlement,
                                         transferId, recordedBy, note }) {
  return repo.insertPayment(client, {
    assignmentId, parcelId, managerId, amountPkr, method: 'cropsify', note,
    isSettlement, recordedBy, transferId,
  });
}

function revokeAssignment(client, assignmentId) {
  return repo.revoke(client, assignmentId);
}

async function notifySalaryPaid(payment) {
  const { rows } = await query('SELECT name FROM parcels WHERE id = $1', [payment.parcel_id]);
  await notifications.notify(payment.manager_id, 'salary_paid', {
    title: `${pkr(payment.amount_pkr)} salary recorded for ${rows[0]?.name || 'your parcel'}`,
    body: payment.is_settlement ? 'Final settlement.' : `Paid on ${isoDay(payment.paid_on)} (${payment.method.replace('_', ' ')}).`,
    entityType: 'parcel', entityId: payment.parcel_id,
  });
}

/** For the attachments module: a manager may open receipts on their own payments. */
function managerCanSeeReceipt(userId, attachmentId) {
  return repo.receiptBelongsToManager(attachmentId, userId);
}

module.exports = {
  validateBands, bandFor, getScale, publishScale, suggestion,
  startSalary, assertSettled,
  getPay, myPay, proposeSalary, withdrawSalaryProposal, answerSalaryProposal, recordPayment, voidPayment, revokeIfSettled, settle,
  managerCanSeeReceipt, karachiToday,
  assertOwner, lockOwnedAssignment, owedSalary, recordTransferPayment, revokeAssignment,
};
