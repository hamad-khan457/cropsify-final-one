const { body, param, query } = require('express-validator');

const SEASONS = ['rabi', 'kharif'];

const createRecommendationValidator = [
  body('parcelId').isUUID().withMessage('parcelId must be a valid UUID'),

  body('season').optional()
    .isIn(SEASONS).withMessage(`season must be one of: ${SEASONS.join(', ')}`),

  body('sowingMonth').optional()
    .isInt({ min: 1, max: 12 }).withMessage('sowingMonth must be 1–12').toInt(),

  // Crops whose sowing window opens within this many days; the default (60) is used
  // whenever no season is given.
  body('sowingWithinDays').optional()
    .isInt({ min: 1, max: 365 }).withMessage('sowingWithinDays must be 1–365').toInt(),

  body('availableWaterMm').optional()
    .isFloat({ min: 0, max: 5000 }).withMessage('availableWaterMm must be 0–5000').toFloat(),

  body('soilEcDsM').optional()
    .isFloat({ min: 0, max: 100 }).withMessage('soilEcDsM must be 0–100').toFloat(),

  body('limit').optional()
    .isInt({ min: 1, max: 10 }).withMessage('limit must be 1–10').toInt(),
];

const recommendationIdValidator = [
  param('id').isUUID().withMessage('Invalid recommendation id'),
];

const acceptRecommendationValidator = [
  ...recommendationIdValidator,
  body('cropId').trim().notEmpty().withMessage('cropId is required')
    .isLength({ max: 64 }).withMessage('cropId must be under 64 characters'),
];

const listRecommendationsValidator = [
  query('parcelId').optional().isUUID().withMessage('parcelId must be a valid UUID'),
];

module.exports = {
  createRecommendationValidator,
  recommendationIdValidator,
  acceptRecommendationValidator,
  listRecommendationsValidator,
};
