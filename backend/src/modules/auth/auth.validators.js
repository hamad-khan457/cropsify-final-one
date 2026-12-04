const { body, param } = require('express-validator');

// The phone's own name for itself ("Samsung Galaxy A51 · Android 14"), shown in
// Security & devices. Optional: older app builds do not send it.
const deviceNameField = body('deviceName').optional({ nullable: true }).isString().trim()
  .isLength({ max: 120 }).withMessage('deviceName is too long');

// A random id the app makes once per install, so signing in again on the same
// phone replaces its old session instead of listing the phone twice. Optional.
const deviceIdField = body('deviceId').optional({ nullable: true }).isString()
  .matches(/^[A-Za-z0-9_-]{16,64}$/).withMessage('deviceId is not valid');


const VALID_ROLES  = ['landowner', 'manager', 'worker'];
const CNIC_REGEX   = /^\d{5}-\d{7}-\d{1}$/;

/**
 * Accept the phone shapes a human actually types -- "0300-1234567",
 * "0300 1234567", "+92 300 1234567" -- and reduce them all to 03XXXXXXXXX
 * before validation runs. The mobile client formats phone numbers for
 * readability, so without this every registration fails validation.
 */
function normalizePhone(value) {
  if (typeof value !== 'string') return value;
  let digits = value.replace(/[^\d]/g, '');
  if (digits.startsWith('92')) digits = '0' + digits.slice(2);   // +92 3XX -> 03XX
  return digits;
}

/** Roles are presented capitalised in the UI ("Landowner") but stored lowercase. */
function normalizeRole(value) {
  return typeof value === 'string' ? value.trim().toLowerCase() : value;
}

/** Emails are stored lowercase; log-in must match regardless of typed case. */
function normalizeIdentifier(value) {
  if (typeof value !== 'string') return value;
  const v = value.trim();
  return v.includes('@') ? v.toLowerCase() : normalizePhone(v);
}

const registerValidator = [
  body('fullName').trim().notEmpty().withMessage('Full name is required')
    .isLength({ min: 2, max: 100 }).withMessage('Full name must be 2–100 characters'),

  body('email').trim().notEmpty().withMessage('Email is required')
    .isEmail().withMessage('Invalid email format').normalizeEmail(),

  body('phone').trim().notEmpty().withMessage('Phone number is required')
    .customSanitizer(normalizePhone)
    .matches(/^03\d{9}$/).withMessage('Invalid Pakistani phone number'),

  body('cnic').trim().notEmpty().withMessage('CNIC is required')
    .matches(CNIC_REGEX).withMessage('CNIC must be in format XXXXX-XXXXXXX-X'),

  body('password').notEmpty().withMessage('Password is required')
    .isLength({ min: 8 }).withMessage('Password must be at least 8 characters')
    .matches(/[A-Z]/).withMessage('Password must contain at least one uppercase letter')
    .matches(/[0-9]/).withMessage('Password must contain at least one number'),

  body('role').notEmpty().withMessage('Role is required')
    .customSanitizer(normalizeRole)
    .isIn(VALID_ROLES).withMessage(`Role must be one of: ${VALID_ROLES.join(', ')}`),
];

// Flutter sends { email, otp, otpType? }
const verifyOtpValidator = [
  deviceNameField,
  deviceIdField,
  body('email').trim().notEmpty().withMessage('Email is required')
    .isEmail().withMessage('Invalid email format').normalizeEmail(),

  body('otp').notEmpty().withMessage('OTP is required')
    .isLength({ min: 6, max: 6 }).withMessage('OTP must be 6 digits')
    .isNumeric().withMessage('OTP must be numeric'),

  body('otpType').optional()
    .isIn(['email_verification', 'phone_verification']).withMessage('Invalid OTP type'),
];

// Flutter sends { email, otpType? }
const resendOtpValidator = [
  body('email').trim().notEmpty().withMessage('Email is required')
    .isEmail().withMessage('Invalid email format').normalizeEmail(),

  body('otpType').optional()
    .isIn(['email_verification', 'phone_verification']).withMessage('Invalid OTP type'),
];

// Flutter sends { email, password } — also accept { identifier, password }
const loginValidator = [
  deviceNameField,
  deviceIdField,
  body('identifier').optional().trim().customSanitizer(normalizeIdentifier),
  body('email').optional().trim().customSanitizer(normalizeIdentifier),

  body('identifier').custom((value, { req }) => {
    if (!value && !req.body.email) {
      throw new Error('Email or phone number is required');
    }
    return true;
  }),

  body('password').notEmpty().withMessage('Password is required'),
];

const refreshValidator = [
  body('refreshToken').notEmpty().withMessage('Refresh token is required'),
];

const forgotPasswordValidator = [
  body('email').trim().notEmpty().isEmail().normalizeEmail()
    .withMessage('Valid email is required'),
];

const resetPasswordValidator = [
  body('token').notEmpty().withMessage('Reset token is required'),
  body('newPassword').notEmpty().withMessage('New password is required')
    .isLength({ min: 8 }).withMessage('Password must be at least 8 characters')
    .matches(/[A-Z]/).withMessage('Password must contain at least one uppercase letter')
    .matches(/[0-9]/).withMessage('Password must contain at least one number'),
];

const resetPasswordOtpValidator = [
  body('email').trim().notEmpty().isEmail().normalizeEmail()
    .withMessage('Valid email is required'),
  body('otp').notEmpty().withMessage('OTP is required')
    .isLength({ min: 6, max: 6 }).isNumeric().withMessage('OTP must be 6 digits'),
  body('newPassword').notEmpty().withMessage('New password is required')
    .isLength({ min: 8 }).withMessage('Password must be at least 8 characters')
    .matches(/[A-Z]/).withMessage('Must contain at least one uppercase letter')
    .matches(/[0-9]/).withMessage('Must contain at least one number'),
];

const sessionIdValidator = [
  param('id').isUUID().withMessage('A valid device id is required'),
];

const sessionLocationValidator = [
  body('location').isString().trim().isLength({ min: 2, max: 160 })
    .withMessage('location must be a place name'),
];

module.exports = {
  sessionIdValidator,
  sessionLocationValidator,
  registerValidator,
  verifyOtpValidator,
  resendOtpValidator,
  loginValidator,
  refreshValidator,
  forgotPasswordValidator,
  resetPasswordValidator,
  resetPasswordOtpValidator,
};