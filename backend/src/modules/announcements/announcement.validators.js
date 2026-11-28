const { body, param } = require('express-validator');

const ROLES = ['landowner', 'manager', 'worker'];

const publishValidator = [
  body('title').trim().isLength({ min: 3, max: 140 }).withMessage('Give a title of 3 to 140 characters'),
  body('body').trim().isLength({ min: 3, max: 2000 }).withMessage('Write the announcement (up to 2000 characters)'),
  body('bodyUr').optional({ values: 'falsy' }).trim().isLength({ max: 2000 })
    .withMessage('The Urdu text can be up to 2000 characters'),
  body('targetRoles').isArray({ min: 1, max: 3 }).withMessage('Choose who it is for'),
  body('targetRoles.*').isIn(ROLES).withMessage('Choose landowners, managers or workers'),
  body('startsAt').optional({ values: 'falsy' }).isISO8601().withMessage('startsAt must be a date and time'),
  body('endsAt').optional({ values: 'falsy' }).isISO8601().withMessage('endsAt must be a date and time'),
  body('reason').optional({ values: 'falsy' }).trim().isLength({ max: 500 }),
];

const endValidator = [
  param('id').isUUID().withMessage('id must be a UUID'),
  body('reason').trim().isLength({ min: 5, max: 500 })
    .withMessage('Say why it is ending early, in at least 5 characters'),
];

const idValidator = [param('id').isUUID().withMessage('id must be a UUID')];

module.exports = { publishValidator, endValidator, idValidator };
