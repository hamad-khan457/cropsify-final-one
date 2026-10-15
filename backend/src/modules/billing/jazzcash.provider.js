/**
 * The only file that talks to JazzCash.
 *
 * Mobile Wallet REST API (v2.0, CNIC enabled): the server sends the landowner's
 * JazzCash number and the last six digits of their CNIC; JazzCash asks them on
 * their phone to approve with their MPIN, and the call answers once they have
 * (or have not). No page, no redirect, nothing for the app to confirm.
 *
 * Every request and every response carries pp_SecureHash, an HMAC-SHA256 keyed
 * with the merchant's integrity salt. A response whose hash does not match is
 * never taken as "paid".
 *
 * Four values in .env turn it on — no code change:
 *
 *   JAZZCASH_MERCHANT_ID      from the sandbox / merchant portal
 *   JAZZCASH_PASSWORD         〃
 *   JAZZCASH_INTEGRITY_SALT   〃 (server only, never sent anywhere)
 *   JAZZCASH_ENV              sandbox (default) or live
 *
 * Until the first three are set, isConfigured() is false and billing says
 * "Payments are not set up" instead of failing.
 */
const crypto = require('crypto');

const BASE_URLS = {
  sandbox: 'https://sandbox.jazzcash.com.pk',
  live: 'https://payments.jazzcash.com.pk',
};
const WALLET_PATH = '/ApplicationAPI/API/2.0/Purchase/DoMWalletTransaction';
const INQUIRY_PATH = '/ApplicationAPI/API/PaymentInquiry/Inquire';

// The wallet call waits while the landowner finds their phone and types the
// MPIN; JazzCash itself gives up at about a minute.
const WALLET_TIMEOUT_MS = 70 * 1000;
const INQUIRY_TIMEOUT_MS = 20 * 1000;

// pp_ResponseCode values that mean "not decided yet": 157 the customer has not
// approved yet, 124 order placed and awaiting payment.
const PENDING_CODES = ['157', '124'];
// What an inquiry's pp_PaymentResponseCode says about a completed payment.
const INQUIRY_PAID_CODES = ['000', '121'];

function isConfigured() {
  return Boolean(process.env.JAZZCASH_MERCHANT_ID && process.env.JAZZCASH_PASSWORD
    && process.env.JAZZCASH_INTEGRITY_SALT);
}

function baseUrl() {
  return BASE_URLS[process.env.JAZZCASH_ENV === 'live' ? 'live' : 'sandbox'];
}

/**
 * JazzCash's pp_SecureHash: the salt, then the value of every non-empty pp_*
 * field in key order, joined with '&', HMAC-SHA256'd with the salt, upper hex.
 */
function sign(fields, salt = process.env.JAZZCASH_INTEGRITY_SALT) {
  const values = Object.keys(fields)
    .filter((k) => k.startsWith('pp') && k !== 'pp_SecureHash')
    .sort()
    .map((k) => fields[k])
    .filter((v) => v !== undefined && v !== null && `${v}` !== '');
  const message = [salt, ...values].join('&');
  return crypto.createHmac('sha256', salt).update(message).digest('hex').toUpperCase();
}

/** True only when the fields carry a hash and it is the one the salt makes. */
function verify(fields, salt = process.env.JAZZCASH_INTEGRITY_SALT) {
  const given = `${fields?.pp_SecureHash || ''}`.toUpperCase();
  if (!given) return false;
  const expected = sign(fields, salt);
  return given.length === expected.length
    && crypto.timingSafeEqual(Buffer.from(given), Buffer.from(expected));
}

/** yyyyMMddHHmmss in Pakistan time (UTC+5, no daylight saving), as JazzCash wants. */
function pktStamp(d) {
  const t = new Date(d.getTime() + 5 * 60 * 60 * 1000);
  const p = (n) => String(n).padStart(2, '0');
  return `${t.getUTCFullYear()}${p(t.getUTCMonth() + 1)}${p(t.getUTCDate())}`
    + `${p(t.getUTCHours())}${p(t.getUTCMinutes())}${p(t.getUTCSeconds())}`;
}

/** 03001234567 → 0300•••4567: what is stored and shown, never the full number. */
function maskWallet(mobileNumber) {
  const n = `${mobileNumber || ''}`;
  return n.length >= 8 ? `${n.slice(0, 4)}•••${n.slice(-4)}` : null;
}

async function post(path, fields, timeoutMs) {
  const res = await fetch(`${baseUrl()}${path}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
    body: JSON.stringify({ ...fields, pp_SecureHash: sign(fields) }),
    signal: AbortSignal.timeout(timeoutMs),
  });
  if (!res.ok) throw new Error(`JazzCash answered HTTP ${res.status}`);
  return res.json();
}

/**
 * The outcome of a wallet charge, as the rest of the app sees it.
 *  paid     000, with a valid hash
 *  pending  not decided yet, or an answer that cannot be trusted as "paid"
 *  failed   anything else — JazzCash's message says why
 */
function walletOutcome(r) {
  const code = `${r?.pp_ResponseCode ?? ''}`;
  const message = r?.pp_ResponseMessage || null;
  const retrievalRef = r?.pp_RetreivalReferenceNo || null;
  const signedOk = verify(r);
  if (r?.pp_SecureHash && !signedOk) {
    // Someone or something altered the answer. Do not act on it; an inquiry
    // (signed separately) will say how the payment really went.
    return { status: 'pending', code, message: 'Could not verify JazzCash’s answer', retrievalRef };
  }
  if (code === '000') {
    return signedOk
      ? { status: 'paid', code, message, retrievalRef }
      : { status: 'pending', code, message, retrievalRef };
  }
  if (PENDING_CODES.includes(code) || code === '') return { status: 'pending', code, message, retrievalRef };
  return { status: 'failed', code, message: message || 'JazzCash declined the payment', retrievalRef };
}

/**
 * Charge a JazzCash mobile account. Never throws for a payment that may have
 * gone through — a timeout or a network failure is 'pending', and the inquiry
 * settles it later.
 */
async function chargeWallet({ txnRefNo, amountPkr, mobileNumber, cnicLast6, description, now = new Date() }) {
  const fields = {
    pp_Language: 'EN',
    pp_MerchantID: process.env.JAZZCASH_MERCHANT_ID,
    pp_SubMerchantID: '',
    pp_Password: process.env.JAZZCASH_PASSWORD,
    pp_TxnRefNo: txnRefNo,
    pp_MobileNumber: mobileNumber,
    pp_CNIC: cnicLast6,
    pp_Amount: String(amountPkr * 100), // paisa
    pp_TxnCurrency: 'PKR',
    pp_TxnDateTime: pktStamp(now),
    pp_TxnExpiryDateTime: pktStamp(new Date(now.getTime() + 60 * 60 * 1000)),
    pp_BillReference: 'cropsifypro',
    pp_Description: description,
    ppmpf_1: '', ppmpf_2: '', ppmpf_3: '', ppmpf_4: '', ppmpf_5: '',
  };
  try {
    return walletOutcome(await post(WALLET_PATH, fields, WALLET_TIMEOUT_MS));
  } catch (err) {
    // Never the number or CNIC in a log line.
    console.error('[jazzcash] wallet call did not complete', { txnRefNo, message: err.message });
    return { status: 'pending', code: null, message: 'No answer from JazzCash yet', retrievalRef: null };
  }
}

/**
 * How a payment went, asked by our reference.
 *  paid / failed  JazzCash has decided
 *  pending        not decided yet
 *  unknown        JazzCash has no such payment (it never arrived), or could not be asked
 */
async function inquire(txnRefNo) {
  const fields = {
    pp_TxnRefNo: txnRefNo,
    pp_MerchantID: process.env.JAZZCASH_MERCHANT_ID,
    pp_Password: process.env.JAZZCASH_PASSWORD,
  };
  let r;
  try {
    r = await post(INQUIRY_PATH, fields, INQUIRY_TIMEOUT_MS);
  } catch (err) {
    console.error('[jazzcash] inquiry failed', { txnRefNo, message: err.message });
    return { status: 'unknown', code: null, message: 'Could not reach JazzCash', retrievalRef: null };
  }
  const retrievalRef = r?.pp_RetreivalReferenceNo || null;
  if (!verify(r)) {
    return { status: 'unknown', code: r?.pp_ResponseCode ?? null, message: 'Could not verify JazzCash’s answer', retrievalRef };
  }
  if (`${r.pp_ResponseCode}` !== '000') {
    return { status: 'unknown', code: `${r.pp_ResponseCode}`, message: r.pp_ResponseMessage || null, retrievalRef };
  }
  const code = `${r.pp_PaymentResponseCode ?? ''}`;
  const message = r.pp_PaymentResponseMessage || r.pp_ResponseMessage || null;
  if (INQUIRY_PAID_CODES.includes(code) || /^completed$/i.test(`${r.pp_Status || ''}`)) {
    return { status: 'paid', code, message, retrievalRef };
  }
  if (PENDING_CODES.includes(code) || code === '') return { status: 'pending', code, message, retrievalRef };
  return { status: 'failed', code, message: message || 'JazzCash declined the payment', retrievalRef };
}

module.exports = {
  isConfigured,
  chargeWallet,
  inquire,
  sign,
  verify,
  maskWallet,
  pktStamp,
  walletOutcome,
};
