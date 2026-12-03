/**
 * A payout account: where Cropsify sends a manager's or a worker's money.
 *
 *  - The number is checked for shape before it is stored: a wallet or Raast ID
 *    is a Pakistani mobile number (03XXXXXXXXX); a bank account is an IBAN
 *    (PK + 22) whose check digits must hold (ISO 13616 mod-97), which catches
 *    nearly every mistyped digit.
 *  - Stored encrypted (pii.utils, like a CNIC), with a keyed fingerprint beside
 *    it so a number two users share can be found without decrypting anything.
 *    Shown everywhere but the admin panel as the last four digits.
 *  - A manager's first account is usable at once; changing it asks for the
 *    password. A WORKER's account — first or changed — only counts once the
 *    worker types the code texted to their own registered phone. A manager who
 *    set up a worker's login and knows its password still cannot point the
 *    worker's wages at their own wallet without the worker's SIM.
 *  - A changed account tells the owner and the people around them, and waits
 *    out a safety hold (system setting) before any money goes to it.
 *  - Flags: the same number as another user's account ('shared'), or another
 *    user's phone number ('other_user_phone'), holds a worker's payout for the
 *    admin; a wallet that is not the worker's own phone ('not_own_phone') is
 *    only shown to the landowner.
 *  - Saving an account wakes the payouts that were waiting for one.
 */
const crypto = require('crypto');
const repo = require('./payouts.repository');
const { transaction } = require('../../config/database');
const pii = require('../../utils/pii.utils');
const { generateOtp } = require('../../utils/otp.utils');
const notifications = require('../notifications/notification.service');
const smsProvider = require('../notifications/sms.provider');
const settings = require('../settings/settings.service');

const METHODS = {
  easypaisa: 'Easypaisa',
  jazzcash: 'JazzCash',
  raast: 'Raast ID',
  bank: 'Bank account',
};

// The 4-letter bank code inside a Pakistani IBAN (positions 5-8).
const BANK_CODES = {
  HABB: 'HBL', MEZN: 'Meezan Bank', UNIL: 'UBL', MUCB: 'MCB Bank', ABPA: 'Allied Bank',
  ALFH: 'Bank Alfalah', NBPA: 'National Bank of Pakistan', BAHL: 'Bank Al Habib',
  SCBL: 'Standard Chartered', FAYS: 'Faysal Bank', ASCM: 'Askari Bank', JSBL: 'JS Bank',
  BKIP: 'BankIslami', SONE: 'Soneri Bank', DUIB: 'Dubai Islamic Bank', BPUN: 'Bank of Punjab',
};

// The worker's confirmation code.
const CODE_MINUTES = 10;
const CODE_MAX_ATTEMPTS = 5;
const CODE_MAX_PER_HOUR = 5;

/** Flags that hold a payout for the admin, and those only shown. */
const HOLDING_FLAGS = ['shared', 'other_user_phone'];
const FLAG_LABELS = {
  shared: 'Another Cropsify user has the same account',
  other_user_phone: 'The wallet number is another Cropsify user’s phone',
  not_own_phone: 'The wallet is not on the worker’s own phone number',
};

function invalid(field, message) {
  return Object.assign(new Error(message), { statusCode: 422, errors: [{ field, message }] });
}

function httpError(statusCode, message, extra = {}) {
  return Object.assign(new Error(message), { statusCode, ...extra });
}

/** "+92 300 1234567", "92300…", "0300-1234567" -> "03001234567", or null. */
function normaliseMobile(raw) {
  let d = `${raw || ''}`.replace(/[\s-]/g, '');
  if (d.startsWith('+92')) d = `0${d.slice(3)}`;
  else if (d.startsWith('92') && d.length === 12) d = `0${d.slice(2)}`;
  return /^03\d{9}$/.test(d) ? d : null;
}

/** ISO 13616: move the first four characters to the end, letters to numbers, mod 97 must be 1. */
function ibanChecksumOk(iban) {
  const moved = iban.slice(4) + iban.slice(0, 4);
  let rest = 0;
  for (const ch of moved) {
    const v = /[A-Z]/.test(ch) ? String(ch.charCodeAt(0) - 55) : ch;
    for (const digit of v) rest = (rest * 10 + Number(digit)) % 97;
  }
  return rest === 1;
}

function normaliseIban(raw) {
  const s = `${raw || ''}`.replace(/\s/g, '').toUpperCase();
  if (!/^PK\d{2}[A-Z]{4}\d{16}$/.test(s)) return { error: 'An IBAN is PK, 2 digits, a 4-letter bank code and 16 digits (24 characters)' };
  if (!ibanChecksumOk(s)) return { error: 'That IBAN does not add up — check each character again' };
  return { iban: s, bankName: BANK_CODES[s.slice(4, 8)] || null };
}

/**
 * Check and normalise what was typed. Returns
 * { method, accountTitle, accountNumber, bankName } or throws a field error.
 */
function cleanAccount({ method, accountTitle, accountNumber, bankName }) {
  if (!METHODS[method]) throw invalid('method', 'Choose Easypaisa, JazzCash, Raast ID or a bank account');
  const title = `${accountTitle || ''}`.trim().replace(/\s+/g, ' ');
  if (title.length < 3 || title.length > 100 || !/^[\p{L}][\p{L} .'-]*$/u.test(title)) {
    throw invalid('accountTitle', 'Enter the name the account is registered in, as the bank or wallet shows it');
  }
  if (method === 'bank') {
    const r = normaliseIban(accountNumber);
    if (r.error) throw invalid('accountNumber', r.error);
    const typedBank = `${bankName || ''}`.trim().slice(0, 80) || null;
    return { method, accountTitle: title, accountNumber: r.iban, bankName: r.bankName || typedBank };
  }
  const mobile = normaliseMobile(accountNumber);
  if (!mobile) {
    throw invalid('accountNumber', `Enter the mobile number of the ${METHODS[method]} account, like 03001234567`);
  }
  return { method, accountTitle: title, accountNumber: mobile, bankName: null };
}

/** What anyone but the admin is shown: never the whole number. */
function present(row, now = new Date()) {
  if (!row) return null;
  const onHold = new Date(row.usable_from) > now;
  return {
    id: row.id,
    method: row.method,
    methodLabel: METHODS[row.method] || row.method,
    accountTitle: row.account_title,
    last4: row.account_last4,
    masked: `•••• ${row.account_last4}`,
    bankName: row.bank_name,
    usableFrom: row.usable_from,
    onHold,
    verifiedVia: row.verified_via || null,
    updatedAt: row.created_at,
  };
}

/** The admin's view: the whole number, decrypted, to pay by hand. */
function presentForAdmin(row) {
  if (!row) return null;
  return { ...present(row), accountNumber: pii.decrypt(row.account_number) };
}

/** A user's current account row (for other modules: they never read the table). */
function accountOf(userId) {
  return repo.currentAccount(userId);
}

/** An account row by id, current or replaced — which one a payout went to. */
function accountById(id) {
  return repo.findAccount(id);
}

/** Plaintext number for the payout call only. */
function numberOf(row) {
  return pii.decrypt(row.account_number);
}

// ---------------------------------------------------------------------------
// Flags
// ---------------------------------------------------------------------------

/** Fill in fingerprints for accounts saved before they existed. Cheap once done. */
async function ensureFingerprints() {
  for (const row of await repo.accountsWithoutFingerprint()) {
    await repo.setFingerprint(row.id, pii.accountHash(pii.decrypt(row.account_number)));
  }
}

/**
 * What is wrong with this account for this user, as flag codes.
 * `number` is the plaintext (normalised) account number.
 */
async function flagsFor(userId, { method, number, fingerprint }, client) {
  await ensureFingerprints();
  const flags = [];
  const fp = fingerprint || pii.accountHash(number);
  if ((await repo.usersSharingAccount(fp, userId, client)).length) flags.push('shared');
  if (method !== 'bank') {
    if ((await repo.usersWithPhone(number, userId, client)).length) flags.push('other_user_phone');
    const me = await repo.phoneOf(userId, client);
    const own = normaliseMobile(me?.phone);
    if (me?.role === 'worker' && own && own !== number) flags.push('not_own_phone');
  }
  return flags;
}

/** Flags of a stored account. */
function accountFlags(account, client) {
  if (!account) return Promise.resolve([]);
  return flagsFor(account.user_id, { method: account.method, number: numberOf(account), fingerprint: account.fingerprint }, client);
}

const holdingFlags = (flags) => flags.filter((f) => HOLDING_FLAGS.includes(f));
const presentFlags = (flags) => flags.map((code) => ({ code, label: FLAG_LABELS[code] || code, holds: HOLDING_FLAGS.includes(code) }));

// ---------------------------------------------------------------------------
// Reading
// ---------------------------------------------------------------------------

function presentRequest(r) {
  if (!r) return null;
  return {
    id: r.id,
    method: r.method,
    methodLabel: METHODS[r.method] || r.method,
    accountTitle: r.account_title,
    masked: `•••• ${r.account_last4}`,
    sentTo: r.sent_to_last4 ? `•••• ${r.sent_to_last4}` : null,
    expiresAt: r.expires_at,
  };
}

async function getMine(userId) {
  const account = await repo.currentAccount(userId);
  const me = await repo.phoneOf(userId);
  const out = { account: present(account), methods: METHODS };
  if (me?.role === 'worker') {
    out.pending = presentRequest(await repo.openAccountRequest(userId));
    out.needsCode = true;
  }
  return out;
}

// ---------------------------------------------------------------------------
// Saving
// ---------------------------------------------------------------------------

/** Tell the owner and the people who pay them that the account changed. */
async function announceChange(userId, account, audience) {
  const shown = present(account);
  const when = shown.onHold
    ? `, from ${new Date(account.usable_from).toLocaleString('en-GB', { timeZone: 'Asia/Karachi', dateStyle: 'medium', timeStyle: 'short' })}.`
    : '.';
  await notifications.notify(userId, 'payout_account_changed', {
    title: 'Your payout details were changed',
    body: `Money now goes to ${shown.methodLabel} ${shown.masked}${when}`
      + ' If this was not you, change your password and contact support now.',
    entityType: 'payout_account', entityId: account.id,
  });
  const me = await repo.phoneOf(userId);
  await Promise.all(audience.map((id) => notifications.notify(id, 'payout_account_changed', {
    title: `${me?.full_name || 'Someone you pay'} changed their payout details`,
    body: `Payments through Cropsify now go to ${shown.methodLabel} ${shown.masked}.`,
    entityType: 'payout_account', entityId: account.id,
  })));
}

/** Payouts that were waiting for an account (or failed on the old one) go again. */
async function wakePayouts(userId) {
  await require('./transfers.service').onAccountSaved(userId);
  await require('../wages/wages.payouts.service').onAccountSaved(userId);
}

/**
 * Save the caller's account. A manager's is saved at once (a change needs the
 * password); a worker's waits for the SMS code (`verifyMine`).
 */
async function saveMine(userId, body, role) {
  if (role === 'worker') return startWorkerAccount(userId, body);

  const clean = cleanAccount(body);
  const hadOne = await repo.hasAnyAccount(userId);
  if (hadOne) {
    if (!body.password) throw invalid('password', 'Enter your password to change where your money is sent');
    await require('../users/users.service').checkPassword(userId, body.password, 'password', 'Password is incorrect');
  }
  const holdHours = hadOne ? await settings.get('payout_account_hold_hours') : 0;

  const { account, owners } = await transaction(async (client) => {
    const saved = await repo.replaceAccount(client, userId, {
      ...clean,
      accountNumber: pii.encrypt(clean.accountNumber),
      accountLast4: clean.accountNumber.slice(-4),
      fingerprint: pii.accountHash(clean.accountNumber),
      verifiedVia: hadOne ? 'password' : 'first',
      holdHours,
    });
    const { rows } = await client.query(
      `SELECT DISTINCT p.owner_id FROM parcel_managers pm JOIN parcels p ON p.id = pm.parcel_id
        WHERE pm.manager_id = $1 AND pm.is_active`,
      [userId],
    );
    return { account: saved, owners: rows.map((r) => r.owner_id) };
  });

  if (hadOne) await announceChange(userId, account, owners);
  await wakePayouts(userId);
  return { account: present(account), methods: METHODS };
}

const codeHash = (requestId, code) => crypto.createHash('sha256').update(`${requestId}:${code}`).digest('hex');

/**
 * Sandbox only: with no SMS gateway set up and not in production, the code is
 * handed back so a demo can go on (the screen says plainly it is a test code).
 */
function sandboxCode(code) {
  return !smsProvider.isConfigured() && process.env.NODE_ENV !== 'production' ? code : undefined;
}

async function startWorkerAccount(userId, body) {
  const clean = cleanAccount(body);
  const me = await repo.phoneOf(userId);
  const to = smsProvider.toE164(me?.phone);
  if (!to) {
    throw invalid('accountNumber', 'Your Cropsify account has no mobile number to send the code to — ask your manager to update it');
  }
  if (await repo.countRecentAccountRequests(userId) >= CODE_MAX_PER_HOUR) {
    throw httpError(429, 'Too many codes asked for — try again in an hour');
  }

  const code = generateOtp();
  const id = crypto.randomUUID();
  const request = await transaction((client) => repo.insertAccountRequest(client, {
    id,
    userId,
    method: clean.method,
    accountTitle: clean.accountTitle,
    accountNumber: pii.encrypt(clean.accountNumber),
    accountLast4: clean.accountNumber.slice(-4),
    bankName: clean.bankName,
    fingerprint: pii.accountHash(clean.accountNumber),
    codeHash: codeHash(id, code),
    sentToLast4: to.slice(-4),
    minutes: CODE_MINUTES,
  }));

  const text = smsProvider.formatSms(`${code} is your code to receive wages in ${METHODS[clean.method]} ${clean.accountNumber.slice(-4)}`,
    'Do not share it with anyone, not even your manager');
  if (smsProvider.isConfigured()) {
    try {
      await smsProvider.send(to, text);
    } catch (err) {
      console.error('[payouts] could not text the account code', { userId, message: err.message });
      throw httpError(502, 'The code could not be sent — try again in a minute');
    }
  } else {
    console.log(`[sms] gateway not configured — would text ${to}: "${text}"`);
  }

  return {
    pending: presentRequest(request),
    sandboxCode: sandboxCode(code),
    account: present(await repo.currentAccount(userId)),
    methods: METHODS,
  };
}

/** The worker typed the code: the account they asked for becomes theirs. */
async function verifyMine(userId, { requestId, code }) {
  const typed = `${code || ''}`.trim();
  const result = await transaction(async (client) => {
    const r = await repo.findAccountRequest(requestId, client, { lock: true });
    if (!r || r.user_id !== userId) throw invalid('code', 'This code request was not found — ask for a new code');
    if (r.used_at) throw invalid('code', 'This code was already used or replaced — ask for a new code');
    if (new Date(r.expires_at) <= new Date()) throw invalid('code', 'The code has expired — ask for a new one');
    if (r.attempts >= CODE_MAX_ATTEMPTS) throw invalid('code', 'Too many wrong codes — ask for a new one');
    if (codeHash(r.id, typed) !== r.code_hash) {
      await repo.noteAccountRequestAttempt(client, r.id);
      return { wrong: true };
    }
    const hadOne = await repo.hasAnyAccount(userId, client);
    const holdHours = hadOne ? await settings.get('payout_account_hold_hours') : 0;
    await repo.useAccountRequest(client, r.id);
    const account = await repo.replaceAccount(client, userId, {
      method: r.method, accountTitle: r.account_title, accountNumber: r.account_number,
      accountLast4: r.account_last4, bankName: r.bank_name, fingerprint: r.fingerprint,
      verifiedVia: 'sms_code', holdHours,
    });
    return { account, hadOne };
  });
  // Outside the transaction, so the wrong attempt is counted even though the call fails.
  if (result.wrong) throw invalid('code', 'That code is not right — check the SMS and try again');

  if (result.hadOne) await announceChange(userId, result.account, await repo.peopleAroundWorker(userId));
  await wakePayouts(userId);
  return { account: present(result.account), methods: METHODS };
}

module.exports = {
  METHODS, HOLDING_FLAGS, FLAG_LABELS, cleanAccount, normaliseMobile, normaliseIban, ibanChecksumOk,
  present, presentForAdmin, getMine, saveMine, verifyMine, numberOf, accountOf, accountById,
  flagsFor, accountFlags, holdingFlags, presentFlags, ensureFingerprints,
};
