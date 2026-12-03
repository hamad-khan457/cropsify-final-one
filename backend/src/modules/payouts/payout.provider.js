/**
 * The only file that sends money out: Cropsify -> a manager's wallet or bank.
 *
 * Real payout rails (Easypaisa's business API, dLocal, a bank's corporate API)
 * all work the same way, and this keeps their shape so one can replace it:
 *
 *   send(payout)     submit a payout; the rail answers with ITS reference and a
 *                    status — usually 'processing', since money takes a moment
 *   inquire(ref)     ask how a submitted payout went: processing / sent / failed
 *   inquireByReference(ours)
 *                    ask about a payout by OUR reference — for a try that failed
 *                    without the rail's reference (a timeout): did it arrive?
 *
 * A failure is either `retryable` (the rail was down, timed out) — try again
 * later — or not (the account does not exist) — a person must look at it.
 *
 * PAYOUT_PROVIDER picks the rail. Only 'sandbox' exists: no money moves, and
 * the outcome is decided the way real sandboxes do it — by magic test values in
 * the account number:
 *
 *   ends in 0000   rejected: the account does not exist      (not retryable)
 *   ends in 1111   the rail times out on every try           (retryable)
 *   anything else  processing, then sent after PAYOUT_SANDBOX_SECONDS (default 5)
 *
 * The sandbox keeps no state: the outcome and the moment it was submitted are
 * written into the reference it hands back, so inquire() survives a restart.
 */
const crypto = require('crypto');

const PROVIDER = () => process.env.PAYOUT_PROVIDER || 'sandbox';
const settleSeconds = () => {
  const n = Number(process.env.PAYOUT_SANDBOX_SECONDS);
  return Number.isFinite(n) && n >= 0 ? n : 5;
};

const OUTCOME_CODES = { ok: 'K', reject: 'R' };

function isConfigured() {
  return PROVIDER() === 'sandbox';
}

function name() {
  return PROVIDER();
}

/** SBX-<base36 ms>-<8 hex>-<outcome>, e.g. SBX-M3K2Q1-9F2A11C0-K */
function sandboxRef(outcome, now = Date.now()) {
  return `SBX-${now.toString(36).toUpperCase()}-${crypto.randomBytes(4).toString('hex').toUpperCase()}-${OUTCOME_CODES[outcome]}`;
}

function parseSandboxRef(ref) {
  const m = /^SBX-([0-9A-Z]+)-[0-9A-F]{8}-([KR])$/.exec(`${ref || ''}`);
  if (!m) return null;
  return { at: parseInt(m[1], 36), outcome: m[2] === 'R' ? 'reject' : 'ok' };
}

/**
 * Submit a payout. `accountNumber` is the plaintext number (decrypted by the
 * caller just for this call; never logged).
 *
 * @returns {Promise<{status:'processing'|'sent'|'failed', ref:string|null,
 *                    code:string|null, message:string|null, retryable?:boolean}>}
 */
async function send({ reference, amountPkr, method, accountNumber }) {
  if (!isConfigured()) {
    return { status: 'failed', ref: null, code: 'NOT_CONFIGURED', message: 'No payout provider is set up', retryable: true };
  }
  if (!(Number(amountPkr) > 0) || !reference || !method) {
    return { status: 'failed', ref: null, code: 'BAD_REQUEST', message: 'The payout request was incomplete', retryable: false };
  }
  const digits = `${accountNumber || ''}`.replace(/\s/g, '');
  if (digits.endsWith('1111')) {
    return { status: 'failed', ref: null, code: 'PROVIDER_TIMEOUT', message: 'The payout network did not answer in time', retryable: true };
  }
  const outcome = digits.endsWith('0000') ? 'reject' : 'ok';
  return { status: 'processing', ref: sandboxRef(outcome), code: 'ACCEPTED', message: null };
}

/**
 * Did a payout we sent under `reference` reach the rail after all? The sandbox
 * keeps no record of a request it timed out on, so the answer is always
 * not_found there; a real rail looks it up by the merchant reference.
 */
async function inquireByReference(reference) {
  if (!reference) return { status: 'not_found', ref: null, code: 'NOT_FOUND', message: null };
  return { status: 'not_found', ref: null, code: 'NOT_FOUND', message: 'The payout network has no record of it' };
}

/** How a submitted payout went, asked by the rail's own reference. */
async function inquire(ref, now = Date.now()) {
  const parsed = parseSandboxRef(ref);
  if (!parsed) return { status: 'failed', code: 'NOT_FOUND', message: 'The payout network has no record of this payout', retryable: false };
  if (now - parsed.at < settleSeconds() * 1000) return { status: 'processing', code: 'PROCESSING', message: null };
  if (parsed.outcome === 'reject') {
    return { status: 'failed', code: 'ACCOUNT_NOT_FOUND', message: 'The receiving account does not exist or is closed', retryable: false };
  }
  return { status: 'sent', code: 'COMPLETED', message: null };
}

module.exports = { isConfigured, name, send, inquire, inquireByReference, parseSandboxRef };
