const { body } = require('express-validator');

// Only what JazzCash needs to ask the landowner to approve. The amount and the
// reference are the server's; anything else in the body is ignored.
const payValidator = [
  body('mobileNumber')
    .customSanitizer((v) => (typeof v === 'string' ? v.replace(/[\s-]/g, '').replace(/^\+92/, '0') : v))
    .matches(/^03\d{9}$/)
    .withMessage('Enter your JazzCash mobile number, e.g. 03001234567'),
  body('cnicLast6')
    .customSanitizer((v) => (typeof v === 'string' ? v.trim() : v))
    .matches(/^\d{6}$/)
    .withMessage('Enter the last 6 digits of your CNIC'),
];

module.exports = { payValidator };
