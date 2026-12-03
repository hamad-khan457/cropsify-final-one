/**
 * Leg 2 — Cropsify pays someone out — as one step, shared by every kind of
 * payout row (a manager transfer, a worker's wage line). The rows keep the same
 * payout_* columns, so the rule lives in one place:
 *
 *   queued / on_hold  find the recipient's current account; none -> on hold
 *                     with a 'no_account' issue; a flagged account (the
 *                     caller's gate) -> on hold with that issue; a new account
 *                     in its safety hold -> on hold until it ends.
 *                     A try that failed before is first CHECKED with the rail
 *                     (did it arrive after all?), and only if not, sent again.
 *   processing        ask the rail how it went.
 *
 * One try; a retryable failure waits PAYOUT_RETRY_MINUTES (30) and tries once
 * more; a second failure, or one that is not retryable, opens a
 * 'payout_failed' issue for the admin.
 *
 * Runs inside the caller's transaction with the row already locked (FOR
 * UPDATE), so the call to the rail is never made twice for one attempt.
 * Returns { outcome, notify?, reason? }: the caller sends notifications after
 * its transaction commits.
 */
const repo = require('./payouts.repository');
const provider = require('./payout.provider');
const accounts = require('./payout.accounts.service');

const MAX_ATTEMPTS = 2;

const retryAfterMinutes = () => {
  const n = Number(process.env.PAYOUT_RETRY_MINUTES);
  return Number.isFinite(n) && n >= 0 ? n : 30;
};

const backoff = () => new Date(Date.now() + retryAfterMinutes() * 60 * 1000);

const where = (account) => `${accounts.METHODS[account.method] || account.method} •••• ${account.account_last4}`;

const OPEN_ISSUE = (issue) => ({
  issue, issueOpenedAt: { now: true }, issueResolvedAt: null,
  resolution: null, resolutionNote: null, resolvedBy: null,
});

/**
 * @param client  the caller's transaction
 * @param row     the locked payout row
 * @param ctx     {
 *   recipientId          user whose payout account receives the money
 *   who                  'manager' | 'worker' — only for the words
 *   reference(attempt)   our reference for one try, unique per row and attempt
 *   amountPkr
 *   update(patch)        writes payout_* columns on this row (camelCase keys)
 *   addEvent(ev)         appends to this row's timeline
 *   gate(account)?       -> null, or { issue, message } to hold the payout
 * }
 */
async function step(client, row, ctx) {
  const { who = 'manager', update, addEvent } = ctx;

  if (['queued', 'on_hold'].includes(row.payout_status)) {
    if (row.next_attempt_at && new Date(row.next_attempt_at) > new Date()) return { outcome: 'not_due' };
    const account = await repo.currentAccount(ctx.recipientId, client);

    if (!account) {
      const already = row.issue === 'no_account' && !row.issue_resolved_at;
      await update({
        payoutStatus: 'on_hold', nextAttemptAt: null,
        payoutMessage: `The ${who} has not added payout details yet`,
        ...(already ? {} : OPEN_ISSUE('no_account')),
      });
      if (!already) {
        await addEvent({ actor: 'system', event: 'issue_opened',
          message: `No payout account — waiting for the ${who} to add one`, detail: { issue: 'no_account' } });
      }
      return { outcome: 'no_account', notify: already ? null : 'no_account' };
    }

    const held = ctx.gate ? await ctx.gate(account) : null;
    if (held) {
      const already = row.issue === held.issue && !row.issue_resolved_at;
      await update({
        payoutStatus: 'on_hold', nextAttemptAt: null, payoutAccountId: account.id, payoutMessage: held.message,
        ...(already ? {} : OPEN_ISSUE(held.issue)),
      });
      if (!already) {
        await addEvent({ actor: 'system', event: 'issue_opened', message: `${held.message} — held for Cropsify support`,
          detail: { issue: held.issue } });
      }
      return { outcome: 'held', notify: already ? null : 'held', reason: held.message };
    }

    if (new Date(account.usable_from) > new Date()) {
      if (row.payout_status !== 'on_hold' || `${row.payout_account_id}` !== `${account.id}`) {
        await addEvent({ actor: 'system', event: 'payout_on_hold',
          message: `New payout details are in their safety hold until ${new Date(account.usable_from).toISOString()}` });
      }
      await update({
        payoutStatus: 'on_hold', nextAttemptAt: account.usable_from, payoutAccountId: account.id,
        payoutMessage: 'Waiting for the new payout account’s safety hold to end',
      });
      return { outcome: 'on_hold' };
    }

    // A try that failed may still have gone through (a timeout says nothing
    // about the far side). Ask the network about it before sending again, so a
    // slow payment is never paid twice.
    if (row.payout_attempts > 0) {
      const previous = ctx.reference(row.payout_attempts);
      const check = await provider.inquireByReference(previous);
      if (check.status === 'sent' || check.status === 'processing') {
        await update({
          payoutStatus: 'processing', payoutRef: check.ref, payoutAccountId: account.id,
          payoutCode: check.code, payoutMessage: null, nextAttemptAt: null,
        });
        await addEvent({ actor: 'payout', event: 'status_checked',
          message: 'Checked with the payout network: the earlier try did go through — not sending again',
          detail: { reference: previous } });
        if (check.status === 'sent') return finishSent(ctx, account, check);
        return { outcome: 'processing' };
      }
      await addEvent({ actor: 'payout', event: 'status_checked',
        message: 'Checked with the payout network: the earlier try did not arrive — sending again',
        detail: { reference: previous } });
    }

    const attempt = row.payout_attempts + 1;
    const r = await provider.send({
      reference: ctx.reference(attempt),
      amountPkr: Number(ctx.amountPkr),
      method: account.method,
      accountNumber: accounts.numberOf(account),
      accountTitle: account.account_title,
    });
    const base = { payoutAttempts: attempt, payoutAccountId: account.id, payoutProvider: provider.name(),
      payoutCode: r.code, payoutMessage: r.message };

    if (r.status === 'processing' || r.status === 'sent') {
      await update({ ...base, payoutRef: r.ref, payoutStatus: 'processing', nextAttemptAt: null });
      await addEvent({ actor: 'payout', event: 'payout_submitted',
        message: `Sent to the payout network for ${where(account)} (attempt ${attempt})`, detail: { ref: r.ref, attempt } });
      if (r.status === 'sent') return finishSent(ctx, account, r);
      return { outcome: 'processing' };
    }
    return failAttempt(ctx, base, r, attempt);
  }

  if (row.payout_status === 'processing') {
    const r = await provider.inquire(row.payout_ref);
    if (r.status === 'processing') return { outcome: 'processing' };
    if (r.status === 'sent') {
      const account = row.payout_account_id ? await repo.findAccount(row.payout_account_id, client) : null;
      return finishSent(ctx, account, r);
    }
    return failAttempt(ctx, { payoutCode: r.code, payoutMessage: r.message }, r, row.payout_attempts);
  }
  return { outcome: 'idle' };
}

async function finishSent(ctx, account, r) {
  await ctx.update({ payoutStatus: 'sent', sentAt: { now: true }, payoutCode: r.code, payoutMessage: null, nextAttemptAt: null });
  await ctx.addEvent({ actor: 'payout', event: 'payout_sent',
    message: account ? `Delivered to ${where(account)}` : 'Delivered', detail: { ref: r.ref || null } });
  return { outcome: 'sent', notify: 'sent' };
}

/** A failed try: retry later if the rail may recover, otherwise open an issue. */
async function failAttempt(ctx, base, r, attempt) {
  if (r.retryable && attempt < MAX_ATTEMPTS) {
    const at = backoff();
    await ctx.update({ ...base, payoutStatus: 'queued', nextAttemptAt: at });
    await ctx.addEvent({ actor: 'payout', event: 'payout_retry_scheduled',
      message: `${r.message || 'The payout did not go through'} — will check and try again in ${retryAfterMinutes()} minutes`,
      detail: { code: r.code, nextAttemptAt: at } });
    return { outcome: 'retry' };
  }
  await ctx.update({ ...base, payoutStatus: 'failed', nextAttemptAt: null, ...OPEN_ISSUE('payout_failed') });
  await ctx.addEvent({ actor: 'payout', event: 'payout_failed',
    message: `${r.message || 'The payout failed'}${r.retryable ? ` — gave up after ${attempt} attempts` : ''}`,
    detail: { code: r.code } });
  await ctx.addEvent({ actor: 'system', event: 'issue_opened', message: 'Raised to Cropsify support',
    detail: { issue: 'payout_failed' } });
  return { outcome: 'failed', notify: 'failed', reason: r.message };
}

module.exports = { MAX_ATTEMPTS, retryAfterMinutes, step };
