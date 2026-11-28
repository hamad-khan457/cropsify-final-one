const { body, param, query } = require('express-validator');

const STATUSES = ['present', 'absent', 'late', 'leave'];
const PK_PHONE = /^03\d{9}$/;
const HH_MM = /^([01]\d|2[0-3]):[0-5]\d$/;

const workerIdValidator = [
  param('id').isUUID().withMessage('A valid worker id is required'),
];

const attendanceIdValidator = [
  param('id').isUUID().withMessage('A valid attendance id is required'),
];

const registerWorkerValidator = [
  body('parcelId').isUUID().withMessage('A valid parcelId is required'),
  // Hiring a worker from the directory sends their account (`userId`); the
  // server takes the name from it, so it is only required without one.
  body('fullName').if((value, { req }) => !req.body.userId)
    .trim().notEmpty().withMessage('The name is required').isLength({ max: 100 }),
  body('phone').optional({ checkFalsy: true }).trim()
    .matches(PK_PHONE).withMessage('Invalid Pakistani phone number'),
  body('skill').optional().trim().isLength({ max: 60 }),
  body('dailyWagePkr').isFloat({ gt: 0, max: 999999 })
    .withMessage('A positive daily wage is required'),
  body('lateDeductionPct').optional().isInt({ min: 0, max: 100 })
    .withMessage('lateDeductionPct must be between 0 and 100'),
  body('shiftStart').optional().matches(HH_MM).withMessage('shiftStart must be HH:MM'),
  body('userId').optional({ nullable: true }).isUUID(),
];

const updateWorkerValidator = [
  ...workerIdValidator,
  body('fullName').optional().trim().notEmpty().isLength({ max: 100 }),
  body('phone').optional({ checkFalsy: true }).trim().matches(PK_PHONE),
  body('skill').optional().trim().isLength({ max: 60 }),
  body('dailyWagePkr').optional().isFloat({ gt: 0, max: 999999 }),
  body('lateDeductionPct').optional().isInt({ min: 0, max: 100 }),
  body('shiftStart').optional().matches(HH_MM),
  body('userId').optional({ nullable: true }).isUUID(),
];

// lat/lng are optional: a check-in with no GPS fix is still a check-in, recorded
// with is_within_geofence = NULL rather than refused. The server stamps the time
// (FR1.39) — except for a check-in the app queued while offline, which sends
// `occurredAt`; the service bounds it and marks the record "recorded offline".
const occurredAtField = body('occurredAt').optional({ nullable: true }).isISO8601()
  .withMessage('occurredAt must be an ISO 8601 time');

const checkInValidator = [
  body('parcelId').optional().isUUID(),
  body('lat').optional({ nullable: true }).isFloat({ min: -90, max: 90 })
    .withMessage('lat must be between -90 and 90'),
  body('lng').optional({ nullable: true }).isFloat({ min: -180, max: 180 })
    .withMessage('lng must be between -180 and 180'),
  occurredAtField,
];

const checkOutValidator = [
  body('parcelId').optional().isUUID(),
  occurredAtField,
];

const overrideValidator = [
  ...attendanceIdValidator,
  body('status').optional().isIn(STATUSES)
    .withMessage(`status must be one of: ${STATUSES.join(', ')}`),
  body('reason').trim().notEmpty().withMessage('Say why you are changing this record')
    .isLength({ min: 3, max: 1000 }),
];

const recordValidator = [
  ...workerIdValidator,
  body('status').isIn(STATUSES).withMessage(`status must be one of: ${STATUSES.join(', ')}`),
  body('workDate').optional().isISO8601().withMessage('workDate must be a date'),
  body('reason').trim().notEmpty().withMessage('Say why you are recording this by hand')
    .isLength({ min: 3, max: 1000 }),
];

// What training a manager can recommend (M1 FE-7). A fixed list, so the topics can
// be counted per worker; the note says anything the list cannot.
const TRAINING_TOPICS = ['pesticide_safety', 'irrigation', 'harvesting', 'machinery', 'crop_care',
  'record_keeping'];

const rateValidator = [
  ...workerIdValidator,
  body('stars').isInt({ min: 1, max: 5 }).withMessage('stars must be between 1 and 5'),
  body('trainingTopics').optional().isArray({ max: TRAINING_TOPICS.length })
    .withMessage('trainingTopics must be a list'),
  body('trainingTopics.*').isIn(TRAINING_TOPICS)
    .withMessage(`Training topics are: ${TRAINING_TOPICS.join(', ')}`),
  body('trainingNote').optional({ values: 'null' }).isString().trim().isLength({ max: 300 })
    .withMessage('The training note is at most 300 characters'),
  // FR1.33 sets the floor at 10 characters, so the note is actually feedback.
  body('feedback').trim().isLength({ min: 10, max: 2000 })
    .withMessage('Write at least 10 characters of feedback'),
];

const listValidator = [
  query('parcelId').optional().isUUID(),
  query('date').optional().isISO8601().withMessage('date must be a date'),
];

const performanceValidator = [
  ...workerIdValidator,
  query('months').optional().isInt({ min: 1, max: 12 }).toInt().withMessage('months must be 1 to 12'),
];

const monthValidator = [
  ...workerIdValidator,
  query('month').optional().isISO8601().withMessage('month must be a date'),
];

const directoryValidator = [
  query('q').optional().trim().isLength({ max: 100 }),
  query('limit').optional().isInt({ min: 1, max: 50 }).toInt(),
  query('offset').optional().isInt({ min: 0 }).toInt(),
];

const profileValidator = [
  // Sent empty to clear it; absent to leave it alone.
  body('location').optional({ nullable: true }).isString().withMessage('Area must be text')
    .trim().isLength({ max: 200 }).withMessage('Area can be at most 200 characters'),
  body('skills').optional().isArray({ max: 10 }).withMessage('At most 10 skills'),
  body('skills.*').isString().trim().isLength({ min: 1, max: 60 }),
  body('yearsExperience').optional({ nullable: true }).isInt({ min: 0, max: 80 })
    .withMessage('Years of experience must be between 0 and 80').toInt(),
  body('isAvailable').optional().isBoolean().withMessage('isAvailable must be true or false')
    .toBoolean(),
];

module.exports = {
  directoryValidator, profileValidator,
  workerIdValidator, attendanceIdValidator, registerWorkerValidator, updateWorkerValidator,
  checkInValidator, checkOutValidator, overrideValidator, recordValidator, rateValidator,
  listValidator, monthValidator, performanceValidator, STATUSES, TRAINING_TOPICS,
};
