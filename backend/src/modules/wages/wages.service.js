/**
 * Workers' wage requests — the manager asks, the landowner approves and pays.
 *
 * The manager never types an amount. The server works out what each worker
 * earned in the period from attendance (workers.periodWage, the same rules as
 * the month view), and the manager only chooses, per worker:
 *   - Cropsify (paid to the worker's own confirmed account) or cash, and
 *   - a bonus or deduction, which needs a reason the landowner reads before
 *     approving. A bonus can at most double what attendance earned.
 *
 * One worker's days can be in only one live request, so nothing is asked for
 * twice. The worker is told what was asked for them, so a manager cannot quietly
 * shave someone's pay. Money moves in wages.payouts.service.
 */
const repo = require('./wages.repository');
const payouts = require('./wages.payouts.service');
const { presentRequest, presentLine } = require('./wages.present');
const workers = require('../workers/worker.service');
const accounts = require('../payouts/payout.accounts.service');
const notifications = require('../notifications/notification.service');
const { transaction } = require('../../config/database');

const MAX_PERIOD_DAYS = 31;
const MAX_AGE_DAYS = 120;

const pkr = (n) => `Rs ${Number(n).toLocaleString('en-US', { maximumFractionDigits: 2 })}`;
const round2 = (n) => Math.round(Number(n) * 100) / 100;

function httpError(statusCode, message, extra = {}) {
  return Object.assign(new Error(message), { statusCode, ...extra });
}
function invalid(field, message) {
  return httpError(422, message, { errors: [{ field, message }] });
}
const notFound = (what = 'Wage request') => httpError(404, `${what} not found`);

/** Today in Pakistan, as YYYY-MM-DD. */
function todayPkt(now = new Date()) {
  return new Date(now.getTime() + 5 * 60 * 60 * 1000).toISOString().slice(0, 10);
}

const daysBetween = (a, b) => Math.round((Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 86400000);

/** A period the server accepts: real dates, in order, finished, at most a month, not ancient. */
function cleanPeriod(from, to) {
  const ok = (d) => /^\d{4}-\d{2}-\d{2}$/.test(`${d}`) && !Number.isNaN(Date.parse(`${d}T00:00:00Z`));
  if (!ok(from)) throw invalid('from', 'Choose the first day of the period');
  if (!ok(to)) throw invalid('to', 'Choose the last day of the period');
  if (to < from) throw invalid('to', 'The last day is before the first day');
  const today = todayPkt();
  if (to > today) throw invalid('to', 'Wages can only be asked for days that have passed');
  if (daysBetween(from, to) + 1 > MAX_PERIOD_DAYS) throw invalid('to', `A wage request covers at most ${MAX_PERIOD_DAYS} days`);
  if (daysBetween(from, today) > MAX_AGE_DAYS) throw invalid('from', `Wages older than ${MAX_AGE_DAYS} days cannot be asked for here`);
  return { from, to };
}

/** What a worker's line would be: earnings, account, flags, and whether the days are taken. */
async function crewPreview(crew, from, to, overlaps) {
  return Promise.all(crew.map(async (w) => {
    const wage = await workers.periodWage(w, from, to);
    const account = w.user_id ? await accounts.accountOf(w.user_id) : null;
    const flags = account ? await accounts.accountFlags(account) : [];
    const taken = overlaps.find((o) => o.worker_id === w.id);
    return { worker: w, wage, account, flags, taken };
  }));
}

// ---------------------------------------------------------------------------
// The manager
// ---------------------------------------------------------------------------

/** Everything the "Request wages" screen shows before the manager sends it. */
async function preview(managerId, { parcelId, from, to }) {
  const period = cleanPeriod(from, to);
  const parcel = await repo.parcelInfo(parcelId);
  if (!parcel) throw notFound('Parcel');
  const crew = await workers.crewOf(managerId, parcelId);
  const overlaps = await repo.overlappingLines(crew.map((w) => w.id), period.from, period.to);
  const rows = await crewPreview(crew, period.from, period.to, overlaps);
  const items = rows.map(({ worker: w, wage, account, flags, taken }) => {
    const canCropsify = Boolean(w.user_id && account);
    return {
      workerId: w.id,
      name: w.full_name,
      linked: Boolean(w.user_id),
      days: { present: wage.present, late: wage.late, absent: wage.absent, leave: wage.leave },
      dailyWagePkr: wage.dailyWagePkr,
      lateDeductionPct: wage.lateDeductionPct,
      earnedPkr: wage.earnedPkr,
      locationMismatches: wage.locationMismatches,
      account: accounts.present(account),
      flags: accounts.presentFlags(flags),
      canCropsify,
      suggestedMethod: canCropsify ? 'cropsify' : 'cash',
      alreadyRequested: taken ? { ref: taken.ref, periodStart: taken.period_start, periodEnd: taken.period_end } : null,
    };
  });
  return {
    parcel: { id: parcel.id, name: parcel.name },
    periodStart: period.from,
    periodEnd: period.to,
    inAppPayments: payouts.inAppEnabled(),
    workers: items,
    earnedPkr: items.filter((i) => !i.alreadyRequested).reduce((s, i) => s + i.earnedPkr, 0),
  };
}

/**
 * Send a wage request. Only the choices are taken from the client; every
 * amount is worked out again here, inside a lock on the parcel, so two
 * requests cannot claim the same days.
 */
async function create(managerId, body) {
  const period = cleanPeriod(body.from, body.to);
  const parcel = await repo.parcelInfo(body.parcelId);
  if (!parcel) throw notFound('Parcel');
  const crew = await workers.crewOf(managerId, body.parcelId);
  const wanted = Array.isArray(body.lines) ? body.lines : [];
  if (!wanted.length) throw invalid('lines', 'Choose at least one worker to pay');
  const seen = new Set();

  // Work out each line before taking the lock: attendance reads are slow-ish
  // and change nothing.
  const planned = [];
  for (const [i, input] of wanted.entries()) {
    const w = crew.find((c) => c.id === input.workerId);
    if (!w) throw invalid(`lines[${i}].workerId`, 'That worker is not on this parcel');
    if (seen.has(w.id)) throw invalid(`lines[${i}].workerId`, `${w.full_name} is listed twice`);
    seen.add(w.id);

    const wage = await workers.periodWage(w, period.from, period.to);
    const adjustment = round2(Number(input.adjustmentPkr) || 0);
    const reason = `${input.adjustmentReason || ''}`.trim().slice(0, 300);
    if (adjustment !== 0 && reason.length < 5) {
      throw invalid(`lines[${i}].adjustmentReason`, `Say why ${w.full_name}’s pay is changed — the landowner reads it`);
    }
    if (adjustment > wage.earnedPkr) {
      throw invalid(`lines[${i}].adjustmentPkr`, `A bonus can be at most what attendance earned (${pkr(wage.earnedPkr)})`);
    }
    const amount = round2(wage.earnedPkr + adjustment);
    if (amount <= 0) {
      throw invalid(`lines[${i}].adjustmentPkr`, `Nothing is owed to ${w.full_name} for these days — leave them out`);
    }

    const method = input.payMethod === 'cash' ? 'cash' : 'cropsify';
    const account = method === 'cropsify' && w.user_id ? await accounts.accountOf(w.user_id) : null;
    if (method === 'cropsify' && !account) {
      throw invalid(`lines[${i}].payMethod`, w.user_id
        ? `${w.full_name} has not added payout details yet — choose cash, or ask them to add them in their app`
        : `${w.full_name} has no Cropsify login, so can only be paid in cash`);
    }
    const flags = account ? await accounts.accountFlags(account) : [];
    planned.push({ w, wage, adjustment, reason: adjustment ? reason : null, amount, method, flags });
  }

  const cropsifyPkr = round2(planned.filter((p) => p.method === 'cropsify').reduce((s, p) => s + p.amount, 0));
  const cashPkr = round2(planned.filter((p) => p.method === 'cash').reduce((s, p) => s + p.amount, 0));

  const request = await transaction(async (client) => {
    await repo.lockParcel(client, parcel.id);
    const overlaps = await repo.overlappingLines(planned.map((p) => p.w.id), period.from, period.to, client);
    if (overlaps.length) {
      const o = overlaps[0];
      const name = planned.find((p) => p.w.id === o.worker_id)?.w.full_name || 'A worker';
      throw httpError(409, `${name} is already in wage request ${o.ref} for some of these days (${o.period_start} to ${o.period_end})`,
        { errors: [{ field: 'lines', message: `${name} is already in wage request ${o.ref}` }] });
    }
    const r = await repo.insertRequest(client, {
      ref: payouts.newRef(), parcelId: parcel.id, ownerId: parcel.owner_id, managerId,
      from: period.from, to: period.to, note: `${body.note || ''}`.trim().slice(0, 500) || null,
      cropsifyPkr, cashPkr,
    });
    for (const [i, p] of planned.entries()) {
      await repo.insertLine(client, {
        requestId: r.id, seq: i + 1, workerId: p.w.id, workerUserId: p.w.user_id, workerName: p.w.full_name,
        present: p.wage.present, late: p.wage.late, absent: p.wage.absent, leave: p.wage.leave,
        dailyWagePkr: p.wage.dailyWagePkr, lateDeductionPct: p.wage.lateDeductionPct,
        earnedPkr: p.wage.earnedPkr, adjustmentPkr: p.adjustment, adjustmentReason: p.reason,
        payMethod: p.method, flags: p.flags,
      });
    }
    await repo.addEvent(client, r.id, null, {
      actor: 'manager', actorId: managerId, event: 'requested',
      message: `Asked for ${pkr(r.total_pkr)} for ${planned.length} worker${planned.length === 1 ? '' : 's'}`
        + (cashPkr > 0 ? ` (${pkr(cashPkr)} in cash)` : ''),
      detail: { cropsifyPkr, cashPkr },
    });
    return r;
  });

  const v = await repo.findRequestView(request.id);
  const flagged = planned.filter((p) => accounts.holdingFlags(p.flags).length).length;
  await notifications.notify(v.owner_id, 'wage_request', {
    title: `${v.manager_name} asks ${pkr(v.total_pkr)} for workers’ wages`,
    body: `${planned.length} worker${planned.length === 1 ? '' : 's'}, ${payouts.periodWords(v)} on ${v.parcel_name}.`
      + (flagged ? ` ${flagged} account${flagged === 1 ? ' needs' : 's need'} a check — see the request.` : '')
      + ' Review and approve it in the app.',
    entityType: 'wage_request', entityId: v.id,
  });
  // The worker sees what was asked for them: a manager cannot quietly shave it.
  for (const line of await repo.listLines(v.id)) {
    const amount = pkr(line.amount_pkr);
    await payouts.notifyWorker(line.worker_user_id, 'wage_request', {
      entityId: line.id,
      ur: { title: `آپ کی اجرت ${amount} منظوری کے لیے بھیجی گئی`,
        body: `${line.days_present + line.days_late} دن کام۔ مالک کی منظوری کے بعد ادائیگی ہو گی۔` },
      en: { title: `Your wages of ${amount} were sent for approval`,
        body: `${line.days_present + line.days_late} days worked. You will be paid once the landowner approves.` },
    });
  }
  return payouts.view(v.id, 'manager');
}

/**
 * Throws 409 UNPAID_WAGES while [worker] has worked days no wage request covers.
 * A removed worker drops out of the crew a request is built from, so removing
 * them first would leave those days unpayable. Days older than a request can
 * reach back to are past asking for here, and a worker on no wage is owed nothing.
 */
async function assertNoUnpaidWages(worker) {
  if (!(Number(worker.daily_wage_pkr) > 0)) return;
  const since = new Date(Date.parse(`${todayPkt()}T00:00:00Z`) - MAX_AGE_DAYS * 86400000)
    .toISOString().slice(0, 10);
  const u = await repo.unrequestedDays(worker.id, since);
  if (!u || !u.days) return;
  const days = `${u.days} worked day${u.days === 1 ? '' : 's'}`;
  throw httpError(409,
    `${worker.full_name} has ${days} not yet paid (${u.first_day} to ${u.last_day}). `
      + 'Request their wages first, then remove them.',
    { details: { code: 'UNPAID_WAGES', days: u.days, firstDay: u.first_day, lastDay: u.last_day } });
}

// ---------------------------------------------------------------------------
// Reading
// ---------------------------------------------------------------------------

const roleFor = (r, userId) => (r.owner_id === userId ? 'landowner' : r.manager_id === userId ? 'manager' : null);

async function list(user, { parcelId, status } = {}) {
  const filter = user.role === 'landowner' ? { ownerId: user.sub } : { managerId: user.sub };
  const rows = await repo.listRequests({ ...filter, parcelId: parcelId || null, status: status || null });
  const role = user.role === 'landowner' ? 'landowner' : 'manager';
  return { items: rows.map((r) => presentRequest(r, { role, inAppPayments: payouts.inAppEnabled() })) };
}

async function getOne(userId, id) {
  const r = await repo.findRequest(id);
  const role = r && roleFor(r, userId);
  if (!role) throw notFound();
  return { request: await payouts.view(id, role), events: await repo.listEvents(id) };
}

// ---------------------------------------------------------------------------
// Closing a request without paying
// ---------------------------------------------------------------------------

async function close(userId, id, { as, reason }) {
  let r = await repo.findRequest(id);
  if (!r || (as === 'landowner' ? r.owner_id : r.manager_id) !== userId) throw notFound();
  if (r.status !== 'submitted') throw httpError(409, 'This wage request is no longer open');
  r = await payouts.closeOpenCheckout(r, as === 'landowner' ? 'Rejected by the landowner' : 'Withdrawn by the manager');
  if (r.status !== 'submitted') throw httpError(409, 'Safepay has just confirmed the payment — this request is approved');

  const done = await transaction(async (client) => {
    const row = await repo.findRequest(id, client, { lock: true });
    if (row.status !== 'submitted' || row.collect_status === 'pending') return null;
    await repo.updateRequest(client, row.id, {
      status: as === 'landowner' ? 'rejected' : 'withdrawn', decidedAt: { now: true },
      ...(as === 'landowner' ? { rejectReason: reason } : {}),
    });
    await repo.cancelLines(client, row.id);
    await repo.addEvent(client, row.id, null, {
      actor: as, actorId: userId, event: as === 'landowner' ? 'rejected' : 'withdrawn',
      message: as === 'landowner' ? `Rejected: ${reason}` : 'Withdrawn by the manager',
    });
    return row;
  });
  if (!done) throw httpError(409, 'This wage request is no longer open');
  return repo.findRequestView(id);
}

async function reject(ownerId, id, { reason }) {
  const text = `${reason || ''}`.trim();
  if (text.length < 3) throw invalid('reason', 'Say why — the manager reads it');
  const v = await close(ownerId, id, { as: 'landowner', reason: text.slice(0, 500) });
  await notifications.notify(v.manager_id, 'wage_request', {
    title: `${v.owner_name} did not approve ${pkr(v.total_pkr)} of wages`,
    body: `${text} — the workers’ days are free to ask for again.`,
    entityType: 'wage_request', entityId: v.id,
  });
  for (const line of await repo.listLines(v.id)) {
    await payouts.notifyWorker(line.worker_user_id, 'wage_request', {
      entityId: line.id,
      ur: { title: 'آپ کی اجرت کی درخواست منظور نہیں ہوئی', body: 'مینیجر دوبارہ درخواست بھیجے گا۔ سوال ہو تو مینیجر سے بات کریں۔' },
      en: { title: 'Your wage request was not approved', body: 'Your manager will send it again. Talk to them if you have a question.' },
    });
  }
  return payouts.view(id, 'landowner');
}

async function withdraw(managerId, id) {
  const v = await close(managerId, id, { as: 'manager' });
  await notifications.notify(v.owner_id, 'wage_request', {
    title: `${v.manager_name} withdrew a wage request of ${pkr(v.total_pkr)}`,
    body: 'Nothing for you to do.', entityType: 'wage_request', entityId: v.id,
  });
  return payouts.view(id, 'manager');
}

// ---------------------------------------------------------------------------
// Cash lines: the manager pays by hand, the worker confirms
// ---------------------------------------------------------------------------

async function markCashPaid(managerId, lineId) {
  const l = await transaction(async (client) => {
    const line = await repo.findLine(lineId, client, { lock: true });
    const r = line && await repo.findRequest(line.wage_request_id, client);
    if (!line || r.manager_id !== managerId) throw notFound('Wage');
    if (line.payout_status === 'cash_paid') return null;
    if (line.payout_status !== 'cash_due') throw httpError(409, 'This worker is not due a cash payment');
    await repo.updateLine(client, line.id, { payoutStatus: 'cash_paid', cashPaidAt: { now: true } });
    await repo.addEvent(client, r.id, line.id, { actor: 'manager', actorId: managerId, event: 'cash_paid',
      message: `The manager paid ${line.worker_name} ${pkr(line.amount_pkr)} in cash` });
    return repo.findLineView(line.id, client);
  });
  if (l) {
    await payouts.notifyWorker(l.worker_user_id, 'wage_sent', {
      entityId: l.id,
      ur: { title: `مینیجر نے بتایا کہ آپ کو ${pkr(l.amount_pkr)} نقد دیے گئے`, body: 'پیسے ملے ہیں تو "مل گیا" دبائیں، ورنہ "نہیں ملا"۔' },
      en: { title: `Your manager says you were paid ${pkr(l.amount_pkr)} in cash`, body: 'Tap “Received” if you got it, or “Not received” if not.' },
    });
    await payouts.tellIfCompleted(l.wage_request_id);
  }
  return presentLine(await repo.findLineView(lineId));
}

// ---------------------------------------------------------------------------
// The worker
// ---------------------------------------------------------------------------

/** The worker's own wage payments, and where their money goes. */
async function mine(userId) {
  const [lines, account] = await Promise.all([repo.linesForWorker(userId), accounts.getMine(userId)]);
  return { lines: lines.map(presentLine), ...account };
}

async function loadOwnLine(client, userId, lineId) {
  const line = await repo.findLine(lineId, client, { lock: true });
  if (!line || line.worker_user_id !== userId) throw notFound('Wage');
  if (!['sent', 'manual', 'cash_paid'].includes(line.payout_status)) throw httpError(409, 'This payment has not been sent to you yet');
  return line;
}

async function confirmReceived(userId, lineId) {
  await transaction(async (client) => {
    const line = await loadOwnLine(client, userId, lineId);
    if (line.received_at) return;
    const openDispute = line.issue === 'not_received' && !line.issue_resolved_at;
    await repo.updateLine(client, line.id, {
      receivedAt: { now: true },
      ...(openDispute ? { issueResolvedAt: { now: true }, resolution: 'confirmed_delivered',
        resolutionNote: 'The worker confirmed it arrived' } : {}),
    });
    await repo.addEvent(client, line.wage_request_id, line.id, { actor: 'worker', actorId: userId, event: 'received',
      message: 'The worker confirmed the money arrived' });
  });
  return presentLine(await repo.findLineView(lineId));
}

async function reportNotReceived(userId, lineId, { note } = {}) {
  const l = await transaction(async (client) => {
    const line = await loadOwnLine(client, userId, lineId);
    if (line.received_at) throw httpError(409, 'You already confirmed this payment arrived');
    if (line.issue === 'not_received' && !line.issue_resolved_at) throw httpError(409, 'You already reported this — support is looking at it');
    const text = `${note || ''}`.trim().slice(0, 500) || null;
    await repo.updateLine(client, line.id, {
      disputedAt: { now: true }, disputeNote: text,
      issue: 'not_received', issueOpenedAt: { now: true }, issueResolvedAt: null,
      resolution: null, resolutionNote: null, resolvedBy: null,
    });
    await repo.addEvent(client, line.wage_request_id, line.id, { actor: 'worker', actorId: userId, event: 'not_received',
      message: text ? `The worker says it has not arrived: “${text}”` : 'The worker says it has not arrived' });
    await repo.addEvent(client, line.wage_request_id, line.id, { actor: 'system', event: 'issue_opened',
      message: 'Raised to Cropsify support', detail: { issue: 'not_received' } });
    return repo.findLineView(line.id, client);
  });
  const how = l.pay_method === 'cash' ? 'in cash' : 'through Cropsify';
  await notifications.notify(l.owner_id, 'wage_issue', {
    title: `${l.worker_name} says ${pkr(l.amount_pkr)} has not arrived`,
    body: `Paid ${how}. Cropsify support is looking into it.`, entityType: 'wage_line', entityId: l.id,
  });
  await notifications.notify(l.manager_id, 'wage_issue', {
    title: `${l.worker_name} says ${pkr(l.amount_pkr)} has not arrived`,
    body: l.pay_method === 'cash' ? 'You marked it paid in cash — talk to them and to the landowner.' : 'Cropsify support is checking with the payout network.',
    entityType: 'wage_line', entityId: l.id,
  });
  return presentLine(l);
}

module.exports = {
  cleanPeriod, preview, create, list, getOne, reject, withdraw, markCashPaid,
  mine, confirmReceived, reportNotReceived, assertNoUnpaidWages,
};
