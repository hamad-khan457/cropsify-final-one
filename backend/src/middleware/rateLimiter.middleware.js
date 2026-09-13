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

/** General API limiter. */
const apiLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  max: 200,
  standardHeaders: true,
  legacyHeaders: false,
  message: { success: false, message: 'Too many requests, please try again later.' },
});

module.exports = { authLimiter, apiLimiter };