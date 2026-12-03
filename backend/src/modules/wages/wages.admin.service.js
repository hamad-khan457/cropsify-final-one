/**
 * The admin's side of workers' wage payouts — the same three ways out as for
 * managers (payouts.admin.service), per worker line:
 *
 *   retry     send it again through the payout rail. On a line held because
 *             the account is flagged, this is "release": support checked the
 *             account and lets the payout go.
 *   manual    support paid the worker by hand — a reference is required, a
 *             slip photo optional
 *   resolve   close the issue without paying (checked it did arrive, or
 *             handled outside the app)
 *
 * Plus closing a request-level issue: money that arrived for a checkout that
 * had already been replaced (refund it or pay it out by hand, then close it).
 * Every action is in the admin audit log and the request's timeline.
 */
const repo = require('./wages.repository');
const payouts = require('./wages.payouts.service');
const { presentLine, presentRequest } = require('./wages.present');
const accounts = require('../payouts/payout.accounts.service');
const notifications = require('../notifications/notification.service');
const auditRepo = require('../admin/admin.audit.repository');
const { transaction, query } = require('../../config/database');

const pkr = (n) => `Rs ${Number(n).toLocaleString('en-US', { maximumFractionDigits: 2 })}`;

function httpError(statusCode, message, extra = {}) {
  return Object.assign(new Error(message), { statusCode, ...extra });
}
function invalid(field, message) {
  return httpError(422, message, { errors: [{ field, message }] });
}
const notFound = () => httpError(404, 'Wage payout not found');

const VIEWS = Object.keys(repo.ADMIN_VIEWS);

async function list({ view = 'attention', search = '', page = 1, limit = 25 }) {
  const safeLimit = Math.min(100, Math.max(1, parseInt(limit, 10) || 25));
  const safePage = Math.max(1, parseInt(page, 10) || 1);
  const [{ rows, total }, counts, requestIssues] = await Promise.all([
    repo.adminList({ view: VIEWS.includes(view) ? view : 'all', search: `${search || ''}`.trim().slice(0, 80),
      limit: safeLimit, offset: (safePage - 1) * safeLimit }),
    repo.adminCounts(),
    repo.openRequestIssues(),
  ]);
  return {
    items: rows.map(presentLine),
    total,
    page: safePage,
    limit: safeLimit,
    requestIssues: requestIssues.map((r) => presentRequest(r)),
    counts: {
      attention: counts.attention + requestIssues.length, inProgress: counts.in_progress, completed: counts.completed,
      cash: counts.cash, awaiting: counts.awaiting, all: counts.all,
      collectedPkr: Number(counts.collected_pkr), paidOutPkr: Number(counts.paid_out_pkr), heldPkr: Number(counts.held_pkr),
    },
  };
}

/** What the admin may do with a line now. */
function actionsFor(l, r) {
  const collected = r.collect_status === 'paid' && l.pay_method === 'cropsify';
  const openIssue = Boolean(l.issue && !l.issue_resolved_at);
  const delivered = ['sent', 'manual'].includes(l.payout_status);
  return {
    retry: collected && ['failed', 'on_hold'].includes(l.payout_status),
    release: collected && l.payout_status === 'on_hold' && openIssue && l.issue === 'account_flagged',
    manual: collected && (['failed', 'on_hold', 'queued'].includes(l.payout_status)
      || (delivered && openIssue && l.issue === 'not_received')),
    resolve: openIssue,
  };
}

/** One worker's payout with its request, the timeline, and the whole account number. */
async function detail(lineId) {
  const l = await repo.findLineView(lineId);
  if (!l) throw notFound();
  const r = await repo.findRequestView(l.wage_request_id);
  const [events, usedAccount, currentAccount, contacts] = await Promise.all([
    repo.listEvents(r.id, l.id),
    l.payout_account_id ? accounts.accountById(l.payout_account_id) : null,
    l.worker_user_id ? accounts.accountOf(l.worker_user_id) : null,
    query('SELECT id, full_name, email, phone FROM users WHERE id = ANY($1::uuid[])',
      [[r.owner_id, r.manager_id, l.worker_user_id].filter(Boolean)]),
  ]);
  const person = (uid) => contacts.rows.find((u) => u.id === uid) || null;
  const flagsNow = currentAccount ? await accounts.accountFlags(currentAccount) : [];
  return {
    line: presentLine(l),
    request: presentRequest(r),
    events,
    accountUsed: accounts.presentForAdmin(usedAccount),
    currentAccount: accounts.presentForAdmin(currentAccount),
    currentFlags: accounts.presentFlags(flagsNow),
    owner: person(r.owner_id),
    manager: person(r.manager_id),
    worker: person(l.worker_user_id),
    actions: actionsFor(l, r),
  };
}

function audit(client, admin, action, l, r, reason, detailObj) {
  return auditRepo.insert(client, {
    adminId: admin.sub, adminEmail: admin.email, action, targetType: 'wage_payout', targetId: l.id,
    reason, detail: { ref: r.ref, worker: l.worker_name, amountPkr: Number(l.amount_pkr), ...detailObj },
  });
}

async function lockLine(client, lineId) {
  const l = await repo.findLine(lineId, client, { lock: true });
  if (!l) throw notFound();
  return { l, r: await repo.findRequest(l.wage_request_id, client) };
}

/** Send again. On a flagged line it also releases the hold: support checked the account. */
async function retry(admin, lineId, { note } = {}) {
  await transaction(async (client) => {
    const { l, r } = await lockLine(client, lineId);
    const can = actionsFor(l, r);
    if (!can.retry) throw httpError(409, 'Only a payout that failed or is on hold can be retried');
    const openIssue = l.issue && !l.issue_resolved_at;
    await repo.updateLine(client, l.id, {
      payoutStatus: 'queued', nextAttemptAt: { now: true }, payoutAttempts: 0,
      ...(can.release ? { flagReleasedAt: { now: true } } : {}),
      ...(openIssue ? { issueResolvedAt: { now: true }, resolution: 'retried', resolvedBy: admin.sub,
        resolutionNote: note || (can.release ? 'Account checked by Cropsify support' : 'Retried by Cropsify support') } : {}),
    });
    await repo.addEvent(client, r.id, l.id, { actor: 'admin', actorId: admin.sub, event: can.release ? 'released' : 'retried',
      message: `${can.release ? 'Support checked the account and released the payout' : 'Support retried the payout'}${note ? `: ${note}` : ''}` });
    await audit(client, admin, 'payout.retry', l, r, note || null, { release: can.release });
  });
  await payouts.advanceLineSafely(lineId);
  return detail(lineId);
}

async function payManually(admin, lineId, { reference, note, slipAttachmentId }) {
  const ref = `${reference || ''}`.trim();
  if (ref.length < 4) throw invalid('reference', 'Enter the transaction ID from the wallet or bank you paid from');
  if (slipAttachmentId) {
    const { rows } = await query('SELECT uploaded_by, kind FROM attachments WHERE id = $1', [slipAttachmentId]);
    if (!rows[0] || rows[0].uploaded_by !== admin.sub || rows[0].kind !== 'payout_slip') {
      throw invalid('slipAttachmentId', 'Upload the slip again — that file is not a payout slip of yours');
    }
  }
  const l = await transaction(async (client) => {
    const { l: row, r } = await lockLine(client, lineId);
    if (!actionsFor(row, r).manual) {
      throw httpError(409, row.payout_status === 'processing'
        ? 'The payout network is still processing this one — wait for its answer before paying by hand'
        : 'This payout cannot be paid by hand now');
    }
    const openIssue = row.issue && !row.issue_resolved_at;
    await repo.updateLine(client, row.id, {
      payoutStatus: 'manual', sentAt: { now: true }, nextAttemptAt: null,
      manualReference: ref.slice(0, 80), manualSlipId: slipAttachmentId || null, receivedAt: null,
      ...(openIssue ? { issueResolvedAt: { now: true }, resolution: 'manual_payment', resolvedBy: admin.sub,
        resolutionNote: note || null } : {}),
    });
    await repo.addEvent(client, r.id, row.id, { actor: 'admin', actorId: admin.sub, event: 'paid_manually',
      message: `Support paid it by hand — reference ${ref}${note ? `. ${note}` : ''}`,
      detail: { reference: ref, slipAttachmentId: slipAttachmentId || null } });
    await audit(client, admin, 'payout.manual', row, r, note || null, { reference: ref, slipAttachmentId: slipAttachmentId || null });
    return repo.findLineView(row.id, client);
  });

  await payouts.notifyWorker(l.worker_user_id, 'wage_sent', {
    entityId: l.id,
    ur: { title: `کراپسیفائی سپورٹ نے آپ کو ${pkr(l.amount_pkr)} بھیج دیے`, body: `حوالہ نمبر ${ref}۔ پیسے ملنے پر "مل گیا" دبائیں۔` },
    en: { title: `${pkr(l.amount_pkr)} sent to you by Cropsify support`, body: `Reference ${ref}. Tap “Received” once you see it.` },
  });
  await notifications.notify(l.owner_id, 'wage_resolved', {
    title: `${l.worker_name} has been paid ${pkr(l.amount_pkr)}`, body: 'Cropsify support completed the payout by hand.',
    entityType: 'wage_line', entityId: l.id,
  });
  await payouts.tellIfCompleted(l.wage_request_id);
  return detail(lineId);
}

async function resolve(admin, lineId, { note }) {
  const text = `${note || ''}`.trim();
  if (text.length < 3) throw invalid('note', 'Say how this was resolved — the worker and landowner see it');
  const l = await transaction(async (client) => {
    const { l: row, r } = await lockLine(client, lineId);
    if (!actionsFor(row, r).resolve) throw httpError(409, 'There is no open issue on this payout');
    await repo.updateLine(client, row.id, {
      issueResolvedAt: { now: true }, resolution: 'confirmed_delivered', resolvedBy: admin.sub, resolutionNote: text,
    });
    await repo.addEvent(client, r.id, row.id, { actor: 'admin', actorId: admin.sub, event: 'issue_resolved',
      message: `Support closed the issue: ${text}` });
    await audit(client, admin, 'payout.resolve', row, r, text, { issue: row.issue });
    return repo.findLineView(row.id, client);
  });
  await payouts.notifyWorker(l.worker_user_id, 'wage_resolved', {
    entityId: l.id,
    ur: { title: `آپ کی ${pkr(l.amount_pkr)} کی ادائیگی پر اپڈیٹ`, body: text },
    en: { title: `Update on your ${pkr(l.amount_pkr)} payment`, body: text },
  });
  await notifications.notify(l.owner_id, 'wage_resolved', {
    title: `Update on ${l.worker_name}’s ${pkr(l.amount_pkr)} payment`, body: text,
    entityType: 'wage_line', entityId: l.id,
  });
  return detail(lineId);
}

/** Close a request-level issue (a late payment), after refunding or paying out by hand. */
async function resolveRequest(admin, requestId, { note }) {
  const text = `${note || ''}`.trim();
  if (text.length < 3) throw invalid('note', 'Say how this was resolved');
  await transaction(async (client) => {
    const r = await repo.findRequest(requestId, client, { lock: true });
    if (!r) throw httpError(404, 'Wage request not found');
    if (!r.issue || r.issue_resolved_at) throw httpError(409, 'There is no open issue on this request');
    await repo.updateRequest(client, r.id, { issueResolvedAt: { now: true }, resolvedBy: admin.sub, resolutionNote: text });
    await repo.addEvent(client, r.id, null, { actor: 'admin', actorId: admin.sub, event: 'issue_resolved',
      message: `Support closed the issue: ${text}` });
    await auditRepo.insert(client, {
      adminId: admin.sub, adminEmail: admin.email, action: 'payout.resolve', targetType: 'wage_request',
      targetId: r.id, reason: text, detail: { ref: r.ref, issue: r.issue },
    });
  });
  return presentRequest(await repo.findRequestView(requestId));
}

module.exports = { VIEWS, list, detail, retry, payManually, resolve, resolveRequest };
