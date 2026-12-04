/**
 * The admin's side of manager payouts: who got paid and who did not, and the
 * three ways a person resolves what the engine could not.
 *
 *   retry     send it again through the payout rail (after the manager fixed
 *             their details, or the rail recovered)
 *   manual    the admin paid it by hand from Cropsify's own wallet or bank —
 *             a transaction reference is required, a slip photo optional
 *   resolve   close the issue without paying: checked with the rail that it
 *             did arrive, or handled outside the app (a refund)
 *   email     write to the manager or the landowner about it — "add your
 *             payout details", "check your number" — without changing it
 *
 * Each is written to the admin audit log and the transfer's own timeline, and
 * tells the manager and the landowner.
 */
const repo = require('./payouts.repository');
const accounts = require('./payout.accounts.service');
const transfers = require('./transfers.service');
const notifications = require('../notifications/notification.service');
// The module, not destructured, so the tests can stand in for the mail server.
const mailer = require('../../utils/email.utils');
const auditRepo = require('../admin/admin.audit.repository');
const { transaction, query } = require('../../config/database');

const pkr = (n) => `Rs ${Number(n).toLocaleString('en-US', { maximumFractionDigits: 2 })}`;

function httpError(statusCode, message, extra = {}) {
  return Object.assign(new Error(message), { statusCode, ...extra });
}

function invalid(field, message) {
  return httpError(422, message, { errors: [{ field, message }] });
}

const notFound = () => httpError(404, 'Payout not found');

const VIEWS = ['attention', 'in_progress', 'completed', 'awaiting', 'failed', 'all'];

async function list({ view = 'attention', search = '', page = 1, limit = 25 }) {
  const safeLimit = Math.min(100, Math.max(1, parseInt(limit, 10) || 25));
  const safePage = Math.max(1, parseInt(page, 10) || 1);
  const [{ rows, total }, counts] = await Promise.all([
    repo.adminList({ view: VIEWS.includes(view) ? view : 'all', search: `${search || ''}`.trim().slice(0, 80),
      limit: safeLimit, offset: (safePage - 1) * safeLimit }),
    repo.adminCounts(),
  ]);
  return {
    items: rows.map(transfers.present),
    total,
    page: safePage,
    limit: safeLimit,
    counts: {
      attention: counts.attention, inProgress: counts.in_progress, completed: counts.completed,
      awaiting: counts.awaiting, failed: counts.failed, all: counts.all,
      collectedPkr: Number(counts.collected_pkr), paidOutPkr: Number(counts.paid_out_pkr),
      heldPkr: Number(counts.held_pkr),
    },
  };
}

/** One payout, with the timeline and the whole account number to pay by hand. */
async function detail(id) {
  const t = await repo.findView(id);
  if (!t) throw notFound();
  const [events, usedAccount, currentAccount, contacts] = await Promise.all([
    repo.listEvents(id),
    t.payout_account_id ? repo.findAccount(t.payout_account_id) : null,
    repo.currentAccount(t.manager_id),
    query(
      `SELECT id, full_name, email, phone FROM users WHERE id = ANY($1::uuid[])`,
      [[t.owner_id, t.manager_id]],
    ),
  ]);
  const person = (uid) => contacts.rows.find((u) => u.id === uid) || null;
  return {
    transfer: transfers.present(t),
    events,
    accountUsed: accounts.presentForAdmin(usedAccount),
    currentAccount: accounts.presentForAdmin(currentAccount),
    owner: person(t.owner_id),
    manager: person(t.manager_id),
    actions: actionsFor(t),
  };
}

/** What the admin may do with it now. */
function actionsFor(t) {
  const collected = t.collect_status === 'paid';
  const openIssue = Boolean(t.issue && !t.issue_resolved_at);
  const delivered = ['sent', 'manual'].includes(t.payout_status);
  return {
    retry: collected && ['failed', 'on_hold'].includes(t.payout_status),
    manual: collected && (['failed', 'on_hold', 'queued'].includes(t.payout_status)
      || (delivered && openIssue && t.issue === 'not_received')),
    resolve: openIssue,
    // Writing to someone never changes the payout, so it is always open.
    email: true,
  };
}

function audit(client, admin, action, t, reason, detailObj) {
  return auditRepo.insert(client, {
    adminId: admin.sub, adminEmail: admin.email, action, targetType: 'manager_transfer', targetId: t.id,
    reason, detail: { ref: t.ref, amountPkr: Number(t.amount_pkr), ...detailObj },
  });
}

async function retry(admin, id, { note } = {}) {
  await transaction(async (client) => {
    const t = await repo.findTransfer(id, client, { lock: true });
    if (!t) throw notFound();
    if (!actionsFor(t).retry) throw httpError(409, 'Only a payout that failed or is on hold can be retried');
    const openIssue = t.issue && !t.issue_resolved_at;
    await repo.update(client, t.id, {
      payoutStatus: 'queued', nextAttemptAt: { now: true }, payoutAttempts: 0,
      ...(openIssue ? { issueResolvedAt: { now: true }, resolution: 'retried', resolvedBy: admin.sub,
        resolutionNote: note || 'Retried by Cropsify support' } : {}),
    });
    await repo.addEvent(client, t.id, { actor: 'admin', actorId: admin.sub, event: 'retried',
      message: note ? `Support retried the payout: ${note}` : 'Support retried the payout' });
    await audit(client, admin, 'payout.retry', t, note || null, {});
  });
  await transfers.advanceSafely(id);
  return detail(id);
}

/** The admin sent the money by hand. The reference is what the manager can check against. */
async function payManually(admin, id, { reference, note, slipAttachmentId }) {
  const ref = `${reference || ''}`.trim();
  if (ref.length < 4) throw invalid('reference', 'Enter the transaction ID from the wallet or bank you paid from');
  if (slipAttachmentId) {
    const { rows } = await query('SELECT uploaded_by, kind FROM attachments WHERE id = $1', [slipAttachmentId]);
    if (!rows[0] || rows[0].uploaded_by !== admin.sub || rows[0].kind !== 'payout_slip') {
      throw invalid('slipAttachmentId', 'Upload the slip again — that file is not a payout slip of yours');
    }
  }
  const t = await transaction(async (client) => {
    const row = await repo.findTransfer(id, client, { lock: true });
    if (!row) throw notFound();
    if (!actionsFor(row).manual) {
      throw httpError(409, row.payout_status === 'processing'
        ? 'The payout network is still processing this one — wait for its answer before paying by hand'
        : 'This payout cannot be paid by hand now');
    }
    const openIssue = row.issue && !row.issue_resolved_at;
    await repo.update(client, row.id, {
      payoutStatus: 'manual', sentAt: { now: true }, nextAttemptAt: null,
      manualReference: ref.slice(0, 80), manualSlipId: slipAttachmentId || null,
      // A fresh delivery: the manager confirms again.
      receivedAt: null,
      ...(openIssue ? { issueResolvedAt: { now: true }, resolution: 'manual_payment', resolvedBy: admin.sub,
        resolutionNote: note || null } : {}),
    });
    await repo.addEvent(client, row.id, { actor: 'admin', actorId: admin.sub, event: 'paid_manually',
      message: `Support paid it by hand — reference ${ref}${note ? `. ${note}` : ''}`,
      detail: { reference: ref, slipAttachmentId: slipAttachmentId || null } });
    await audit(client, admin, 'payout.manual', row, note || null, { reference: ref, slipAttachmentId: slipAttachmentId || null });
    return repo.findView(row.id, client);
  });

  await notifications.notify(t.manager_id, 'payout_sent', {
    title: `${pkr(t.amount_pkr)} sent to you by Cropsify support`,
    body: `Reference ${ref}. Tap “Received” in My pay once you see it.`,
    entityType: 'manager_transfer', entityId: t.id,
  });
  await notifications.notify(t.owner_id, 'payout_resolved', {
    title: `${t.manager_name} has been paid ${pkr(t.amount_pkr)}`,
    body: 'Cropsify support completed the payout by hand.',
    entityType: 'manager_transfer', entityId: t.id,
  });
  return detail(id);
}

/** Close an open issue without paying again. */
async function resolve(admin, id, { note }) {
  const text = `${note || ''}`.trim();
  if (text.length < 3) throw invalid('note', 'Say how this was resolved — the manager and landowner see it');
  const t = await transaction(async (client) => {
    const row = await repo.findTransfer(id, client, { lock: true });
    if (!row) throw notFound();
    if (!actionsFor(row).resolve) throw httpError(409, 'There is no open issue on this payout');
    await repo.update(client, row.id, {
      issueResolvedAt: { now: true }, resolution: 'confirmed_delivered', resolvedBy: admin.sub, resolutionNote: text,
    });
    await repo.addEvent(client, row.id, { actor: 'admin', actorId: admin.sub, event: 'issue_resolved',
      message: `Support closed the issue: ${text}` });
    await audit(client, admin, 'payout.resolve', row, text, { issue: row.issue });
    return repo.findView(row.id, client);
  });
  await notifications.notify(t.manager_id, 'payout_resolved', {
    title: `Update on your ${pkr(t.amount_pkr)} payment`,
    body: text,
    entityType: 'manager_transfer', entityId: t.id,
  });
  return detail(id);
}

const RECIPIENTS = { manager: 'manager', landowner: 'landowner' };

/**
 * Email the manager (or the landowner) about this payout, in the admin's own
 * words. Nothing about the payout changes; the email is written to its
 * timeline and to the audit log, and only once the mail server took it.
 */
async function email(admin, id, { to = 'manager', message }) {
  const text = `${message || ''}`.trim();
  if (text.length < 10) throw invalid('message', 'Write the message to send (at least 10 characters)');
  const role = RECIPIENTS[to];
  if (!role) throw invalid('to', 'Send it to the manager or the landowner');

  const t = await repo.findView(id);
  if (!t) throw notFound();
  const { rows: [person] } = await query(
    'SELECT full_name, email FROM users WHERE id = $1', [role === 'manager' ? t.manager_id : t.owner_id]);
  if (!person?.email) throw invalid('to', `The ${role} has no email address on their account`);

  try {
    await mailer.sendPayoutIssueEmail(person.email, {
      name: person.full_name, ref: t.ref, amountPkr: t.amount_pkr, message: text,
    });
  } catch (err) {
    console.error('[payouts] issue email failed:', err.message);
    throw httpError(502, 'The email could not be sent — check the mail server settings and try again',
      { expose: true });
  }

  await transaction(async (client) => {
    await repo.addEvent(client, t.id, { actor: 'admin', actorId: admin.sub, event: 'emailed',
      message: `Support emailed the ${role}`, detail: { to: role } });
    await audit(client, admin, 'payout.email', t, text.slice(0, 500), { to: role });
  });
  return detail(id);
}

function slipVisibleTo(attachmentId, userId) {
  return repo.slipVisibleTo(attachmentId, userId);
}

module.exports = { VIEWS, list, detail, retry, payManually, resolve, email, slipVisibleTo };
