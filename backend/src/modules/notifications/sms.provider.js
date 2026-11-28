/**
 * The only file that talks to an SMS gateway — Twilio's REST API.
 *
 * WRITTEN BUT SWITCHED OFF. Sending SMS costs money per message (Twilio bills
 * every text, and a Pakistani number adds carrier fees), so this build ships
 * without a gateway account. Everything up to the HTTP request is real: which
 * notifications qualify (urgent ones, with the user's SMS switch on, outside
 * quiet hours unless urgent), the number format, the one-SMS length limit, the
 * request itself. Adding three values to .env turns it on — no code change:
 *
 *   TWILIO_ACCOUNT_SID   ACxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
 *   TWILIO_AUTH_TOKEN    the account's auth token
 *   TWILIO_FROM          the Twilio number texts come from, e.g. +15005550006
 *
 * Until then isConfigured() is false and notify() logs what it would have sent.
 * No SDK: one HTTPS POST with Basic auth, through Node's built-in fetch.
 */
const API_BASE = 'https://api.twilio.com/2010-04-01';

/** One SMS segment of plain text. Longer messages are split — and billed — per segment. */
const MAX_SMS_CHARS = 160;

class SmsProviderError extends Error {
  constructor(message, { status } = {}) {
    super(message);
    this.name = 'SmsProviderError';
    this.status = status;
  }
}

function credentials() {
  const sid = process.env.TWILIO_ACCOUNT_SID;
  const token = process.env.TWILIO_AUTH_TOKEN;
  const from = process.env.TWILIO_FROM;
  return sid && token && from ? { sid, token, from } : null;
}

function isConfigured() {
  return Boolean(credentials());
}

/**
 * A Pakistani mobile number in the international form gateways expect.
 *   03001234567 → +923001234567     923001234567 → +923001234567
 * Null for anything that is not a Pakistani mobile — better no text than one
 * sent to a wrong number.
 */
function toE164(phone) {
  const digits = String(phone || '').replace(/[^\d+]/g, '');
  if (/^03\d{9}$/.test(digits)) return `+92${digits.slice(1)}`;
  if (/^923\d{9}$/.test(digits)) return `+${digits}`;
  if (/^\+923\d{9}$/.test(digits)) return digits;
  return null;
}

/** "Cropsify: <title>. <body>" in one SMS, cut with an ellipsis if it has to be. */
function formatSms(title, body) {
  const text = `Cropsify: ${title}${body ? `. ${body}` : ''}`.replace(/\s+/g, ' ').trim();
  return text.length <= MAX_SMS_CHARS ? text : `${text.slice(0, MAX_SMS_CHARS - 1)}…`;
}

/**
 * Send one SMS. Resolves with the gateway's message id.
 * Throws SmsProviderError when not configured or when Twilio refuses.
 */
async function send(to, text, { timeoutMs = 8000 } = {}) {
  const creds = credentials();
  if (!creds) throw new SmsProviderError('SMS gateway is not configured');

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const res = await fetch(`${API_BASE}/Accounts/${creds.sid}/Messages.json`, {
      method: 'POST',
      signal: controller.signal,
      headers: {
        Authorization: `Basic ${Buffer.from(`${creds.sid}:${creds.token}`).toString('base64')}`,
        'Content-Type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({ To: to, From: creds.from, Body: text }),
    });
    const payload = await res.json().catch(() => ({}));
    if (!res.ok) {
      throw new SmsProviderError(payload.message || `SMS gateway returned ${res.status}`,
        { status: res.status });
    }
    return payload.sid || null;
  } catch (err) {
    if (err instanceof SmsProviderError) throw err;
    throw new SmsProviderError(err.name === 'AbortError' ? 'SMS gateway timed out' : err.message);
  } finally {
    clearTimeout(timer);
  }
}

module.exports = { isConfigured, send, toE164, formatSms, MAX_SMS_CHARS, SmsProviderError, API_BASE };
