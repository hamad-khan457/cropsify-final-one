/**
 * The only file that talks to Safepay (Payments 2.0, hosted checkout).
 *
 * Safepay is a Pakistani gateway: one hosted page takes cards and, where the
 * merchant has them enabled, mobile wallets.
 *
 *  1. The server opens a payment session for the amount in plans.js
 *     (POST /order/payments/v3/ — amounts in paisa) and gets a tracker.
 *  2. It gets a short-lived checkout token (POST /client/passport/v1/token)
 *     and builds the hosted checkout link; the app opens it in the browser.
 *  3. Safepay sends the browser back to our return page. That visit proves
 *     nothing on its own: the server asks Safepay about the tracker
 *     (GET /reporter/api/v1/payments/:tracker) and only TRACKER_ENDED, for
 *     the amount we asked for, counts as paid. A webhook, when one is set up,
 *     only prompts the same question sooner.
 *
 * Server calls authenticate with the secret key in X-SFPY-MERCHANT-SECRET.
 * Values in .env turn it on — no code change:
 *
 *   SAFEPAY_API_KEY         sec_…  the public key (merchant_api_key)
 *   SAFEPAY_SECRET_KEY      …      server only, never sent anywhere
 *   SAFEPAY_WEBHOOK_SECRET  …      optional: Developer → Endpoints → View shared secret
 *   SAFEPAY_ENV             sandbox (default) or production
 *
 * Until the first two are set, isConfigured() is false and billing says
 * "Payments are not set up" instead of failing.
 */
const crypto = require('crypto');

const BASE_URLS = {
  sandbox: 'https://sandbox.api.getsafepay.com',
  production: 'https://api.getsafepay.com',
};
const CHECKOUT_URLS = {
  sandbox: 'https://sandbox.api.getsafepay.com/embedded/',
  production: 'https://getsafepay.com/embedded/',
};
const TIMEOUT_MS = 20 * 1000;

const PENDING_STATES = ['TRACKER_STARTED', 'TRACKER_AUTHORIZED', 'TRACKER_ENROLLED'];
const FAILED_WORDS = {
  TRACKER_CANCELLED: 'The payment was cancelled',
  TRACKER_EXPIRED: 'The checkout expired before it was paid',
  TRACKER_VOIDED: 'The payment was voided',
  TRACKER_REVERSED: 'The payment was reversed',
  TRACKER_REFUNDED: 'The payment was refunded',
};

function isConfigured() {
  return Boolean(process.env.SAFEPAY_API_KEY && process.env.SAFEPAY_SECRET_KEY);
}

function env() {
  return process.env.SAFEPAY_ENV === 'production' ? 'production' : 'sandbox';
}

async function call(method, path, body) {
  const res = await fetch(`${BASE_URLS[env()]}${path}`, {
    method,
    headers: {
      Accept: 'application/json',
      'Content-Type': 'application/json',
      'X-SFPY-MERCHANT-SECRET': process.env.SAFEPAY_SECRET_KEY,
    },
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  const json = await res.json().catch(() => null);
  if (!res.ok) {
    throw Object.assign(new Error(`Safepay answered HTTP ${res.status}`), { status: res.status });
  }
  return json;
}

/**
 * A payment session for `amountPkr`, and the hosted checkout link for it.
 * `redirectUrl` / `cancelUrl` are our pages the browser returns to.
 */
async function createCheckout({ txnRefNo, amountPkr, redirectUrl, cancelUrl }) {
  const session = await call('POST', '/order/payments/v3/', {
    merchant_api_key: process.env.SAFEPAY_API_KEY,
    intent: 'CYBERSOURCE',
    mode: 'payment',
    currency: 'PKR',
    amount: Math.round(Number(amountPkr) * 100), // paisa — Safepay counts in the lowest denomination
    metadata: { order_id: txnRefNo },
  });
  const tracker = session?.data?.tracker?.token;
  if (!tracker) throw new Error('Safepay did not return a payment session');

  const passport = await call('POST', '/client/passport/v1/token', {});
  const tbt = typeof passport?.data === 'string' ? passport.data : passport?.data?.token;
  if (!tbt) throw new Error('Safepay did not return a checkout token');

  const query = new URLSearchParams({
    environment: env(),
    tracker,
    tbt,
    source: 'hosted',
    order_id: txnRefNo,
    redirect_url: redirectUrl,
    cancel_url: cancelUrl,
  });
  return { tracker, checkoutUrl: `${CHECKOUT_URLS[env()]}?${query}` };
}

/**
 * What Safepay's report on a tracker means for us. Paid only when the tracker
 * has ended AND it was for the amount we asked for — a mismatch is never paid
 * (it stays pending, logged, for someone to look at).
 */
function reportOutcome(report, expectedPaisa) {
  const t = report?.data?.tracker || report?.data || {};
  const state = `${t.state || ''}`;
  if (state === 'TRACKER_ENDED') {
    // The reporter sends { currency: 'PKR', amount: 450000 }; a bare number is
    // accepted too. Either way the amount is in paisa.
    const quoted = t.purchase_totals?.quote_amount ?? t.amount ?? null;
    const amount = quoted !== null && typeof quoted === 'object' ? quoted.amount ?? null : quoted;
    const currency = quoted !== null && typeof quoted === 'object' ? quoted.currency : null;
    if ((amount != null && Number(amount) !== Number(expectedPaisa)) || (currency && currency !== 'PKR')) {
      console.error('[safepay] paid amount does not match', { tracker: t.token, quoted, expectedPaisa });
      return { status: 'pending', code: 'AMOUNT_MISMATCH', message: 'The paid amount needs checking' };
    }
    return { status: 'paid', code: state, message: null };
  }
  if (FAILED_WORDS[state]) return { status: 'failed', code: state, message: FAILED_WORDS[state] };
  if (PENDING_STATES.includes(state) || !state) return { status: 'pending', code: state || null, message: null };
  return { status: 'pending', code: state, message: null };
}

/**
 * How a payment went, asked by its tracker.
 *  paid / failed / pending   Safepay has said
 *  unknown                   no such tracker (code NOT_FOUND), or Safepay could not be asked
 */
async function inquire(tracker, expectedPaisa) {
  try {
    return reportOutcome(await call('GET', `/reporter/api/v1/payments/${encodeURIComponent(tracker)}`), expectedPaisa);
  } catch (err) {
    console.error('[safepay] payment lookup failed', { tracker, message: err.message });
    if (err.status === 404) return { status: 'unknown', code: 'NOT_FOUND', message: 'Safepay has no record of this payment' };
    return { status: 'unknown', code: null, message: 'Could not reach Safepay' };
  }
}

function hmacHex(secret, bytes) {
  return crypto.createHmac('sha512', secret).update(bytes).digest('hex');
}

function sameHex(a, b) {
  const x = Buffer.from(`${a}`.toLowerCase());
  const y = Buffer.from(`${b}`.toLowerCase());
  return x.length === y.length && crypto.timingSafeEqual(x, y);
}

/**
 * A webhook is Safepay's only if X-SFPY-SIGNATURE is the HMAC-SHA512 (hex) of
 * it with the endpoint's shared secret. Safepay's docs show both the raw body
 * and JSON.stringify(body.data) being signed (the latter is what their own SDK
 * checks), so either is accepted. False when no secret is configured.
 */
function verifyWebhook(rawBody, body, signature, secret = process.env.SAFEPAY_WEBHOOK_SECRET) {
  if (!secret || !signature) return false;
  const candidates = [rawBody];
  if (body?.data !== undefined) candidates.push(Buffer.from(JSON.stringify(body.data)));
  return candidates.some((bytes) => bytes && sameHex(signature, hmacHex(secret, bytes)));
}

module.exports = { isConfigured, createCheckout, inquire, reportOutcome, verifyWebhook, env };
