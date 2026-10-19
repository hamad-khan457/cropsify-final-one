const rateLimit = require('express-rate-limit');

// 20 requests per 15 minutes is far too tight for real use: one sign-up burns
// a register, several verify attempts and a resend or two, and hitting the cap
// blocks the resend itself -- leaving the user stuck on a dead code with no way
// forward. Configurable, and generous in development.
const AUTH_MAX = parseInt(
  process.env.AUTH_RATE_LIMIT_MAX ||
    (process.env.NODE_ENV === 'production' ? '40' : '300'),
  10,
);

/** Strict limiter for auth endpoints (login, OTP resend). */
const authLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  max: AUTH_MAX,
  standardHeaders: true,
  legacyHeaders: false,
  message: { success: false, message: 'Too many requests, please try again later.' },
});

// 200 per 15 minutes was below what the app sends on its own: an open message
// thread refreshes every 5 s (180 requests in the window), the feed polls each
// minute, and signing in fires a request per section. It is counted per IP, so
// an emulator, a phone and the admin panel behind one address share it — as do
// workers behind a mobile carrier's shared address. Configurable, and generous
// in development, like AUTH_MAX above.
const API_MAX = parseInt(
  process.env.API_RATE_LIMIT_MAX ||
    (process.env.NODE_ENV === 'production' ? '1000' : '5000'),
  10,
);

/** General API limiter. */
const apiLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  max: API_MAX,
  standardHeaders: true,
  legacyHeaders: false,
  message: { success: false, message: 'Too many requests, please try again later.' },
});

module.exports = { authLimiter, apiLimiter };