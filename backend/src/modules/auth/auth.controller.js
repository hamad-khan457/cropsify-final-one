const authService = require('./auth.service');
const { success } = require('../../utils/response.utils');

async function register(req, res, next) {
  try {
    const { fullName, email, phone, cnic, password, role } = req.body;
    const result = await authService.register({ fullName, email, phone, cnic, password, role });
    // Echo the normalised email -- validators lowercase it and strip Gmail dots,
    // so the client must use this value (not what the user typed) for verify-otp.
    return success(res, { ...result, email }, 'Registration successful', 201);
  } catch (err) {
    next(err);
  }
}

// Flutter sends { email, otp, otpType? }.
// Default MUST be 'email_verification' -- that is the only value the service
// treats as the registration path. Defaulting to anything else sends a brand
// new sign-up down the "user already exists" branch and 404s.
async function verifyOtp(req, res, next) {
  try {
    const { email, otp, otpType } = req.body;
    const result = await authService.verifyOtpByEmail(email, otp, otpType || 'email_verification', {
      deviceName: req.body.deviceName,
      deviceId: req.body.deviceId,
      deviceInfo: req.headers['user-agent'] || null,
      ipAddress: req.ip,
    });
    return success(res, result, 'OTP verified successfully');
  } catch (err) {
    next(err);
  }
}

// Flutter sends { email, otpType? }
async function resendOtp(req, res, next) {
  try {
    const { email, otpType } = req.body;
    const result = await authService.resendOtpByEmail(email, otpType || 'email_verification');
    return success(res, result, result.message);
  } catch (err) {
    next(err);
  }
}

// Flutter sends { email, password } — also handles { identifier, password }
async function login(req, res, next) {
  try {
    const identifier = req.body.identifier || req.body.email;
    const { password } = req.body;
    const deviceInfo = req.headers['user-agent'] || 'unknown';
    const ipAddress  = req.ip;
    const result = await authService.login({
      identifier, password, deviceInfo, ipAddress,
      deviceName: req.body.deviceName, deviceId: req.body.deviceId,
    });
    return success(res, result, 'Login successful');
  } catch (err) {
    next(err);
  }
}

async function refreshTokens(req, res, next) {
  try {
    const { refreshToken } = req.body;
    const tokens = await authService.refreshTokens(refreshToken);
    return success(res, tokens, 'Tokens refreshed');
  } catch (err) {
    next(err);
  }
}

async function logout(req, res, next) {
  try {
    const { refreshToken, logoutAll } = req.body;
    const userId = req.user?.sub;
    const result = await authService.logout(refreshToken, logoutAll === true, userId);
    return success(res, {}, result.message);
  } catch (err) {
    next(err);
  }
}

async function forgotPasswordSignedIn(req, res, next) {
  try {
    const result = await authService.forgotPasswordSignedIn(req.user.sub, req.user.sid || null);
    return success(res, { email: result.email }, result.message);
  } catch (err) {
    next(err);
  }
}

async function forgotPassword(req, res, next) {
  try {
    const { email } = req.body;
    const result = await authService.forgotPassword(email);
    return success(res, {}, result.message);
  } catch (err) {
    next(err);
  }
}

async function resetPassword(req, res, next) {
  try {
    const { token, newPassword } = req.body;
    const result = await authService.resetPassword(token, newPassword);
    return success(res, {}, result.message);
  } catch (err) {
    next(err);
  }
}

async function forgotPasswordOtp(req, res, next) {
  try {
    const { email } = req.body;
    const result = await authService.forgotPasswordOtp(email);
    return success(res, {}, result.message);
  } catch (err) { next(err); }
}

async function resetPasswordWithOtp(req, res, next) {
  try {
    const { email, otp, newPassword } = req.body;
    const result = await authService.resetPasswordWithOtp(email, otp, newPassword);
    return success(res, {}, result.message);
  } catch (err) { next(err); }
}

// ─── Signed-in devices ─────────────────────────────────────────────────────────

async function listSessions(req, res, next) {
  try {
    const sessions = await authService.listSessions(req.user.sub, req.user.sid || null);
    return success(res, { sessions }, 'Devices fetched');
  } catch (err) { next(err); }
}

async function logoutSession(req, res, next) {
  try {
    await authService.logoutSession(req.user.sub, req.params.id);
    return success(res, {}, 'Logged out of that device');
  } catch (err) { next(err); }
}

async function logoutOtherSessions(req, res, next) {
  try {
    const count = await authService.logoutOtherSessions(req.user.sub, req.user.sid || null);
    return success(res, { count },
      count === 0 ? 'No other devices were logged in' : `Logged out ${count} other device${count === 1 ? '' : 's'}`);
  } catch (err) { next(err); }
}

async function reportSessionLocation(req, res, next) {
  try {
    await authService.reportSessionLocation(req.user.sid || null, req.body.location);
    return success(res, {}, 'Location noted');
  } catch (err) { next(err); }
}

module.exports = {
  forgotPasswordSignedIn,
  listSessions,
  logoutSession,
  logoutOtherSessions,
  reportSessionLocation,
  register,
  verifyOtp,
  resendOtp,
  login,
  refreshTokens,
  logout,
  forgotPassword,
  resetPassword,
  forgotPasswordOtp,
  resetPasswordWithOtp,
};