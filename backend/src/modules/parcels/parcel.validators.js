const { body } = require('express-validator');

const SOIL_TYPES = ['clay','sandy','loamy','clay-loam','sandy-loam','silt','silty-clay'];
const IRRIGATION = ['canal','tubewell','rainwater','drip','sprinkler','other'];
const SEASONS    = ['rabi','kharif','zaid'];

// Shared by create and update. Two things are deliberately missing:
//
//   areaAcres   - accepted and ignored. It is measured from the boundary by
//                 PostGIS, so whatever the client sends is not rejected (old app
//                 builds still send it) and not used either.
//   coordinates - checked by parcel.geometry.js instead, which needs a database
//                 connection to catch self-intersections. Doing it there is what
//                 lets create and PATCH share one rule and one 422.
//
// The location and the soil-test values accept null, so a landowner correcting a
// pH or NPK typed in by mistake can clear it rather than only overwrite it with
// another guess.
const nullable = { values: 'null' };

const parcelFields = [
  body('location').optional(nullable).trim().isLength({ max: 200 }),

  body('soilType').optional()
    .isIn(SOIL_TYPES).withMessage(`Soil type must be one of: ${SOIL_TYPES.join(', ')}`),

  body('phLevel').optional(nullable)
    .isFloat({ min: 0, max: 14 }).withMessage('pH must be 0–14'),

  body('soilEcDsM').optional(nullable)
    .isFloat({ min: 0, max: 100 }).withMessage('Soil salinity (EC) must be 0–100 dS/m'),

  body('nitrogen').optional(nullable)
    .isFloat({ min: 0 }).withMessage('Nitrogen (N) must be a positive number'),

  body('phosphorus').optional(nullable)
    .isFloat({ min: 0 }).withMessage('Phosphorus (P) must be a positive number'),

  body('potassium').optional(nullable)
    .isFloat({ min: 0 }).withMessage('Potassium (K) must be a positive number'),

  body('irrigation').optional()
    .isIn(IRRIGATION).withMessage(`Irrigation must be one of: ${IRRIGATION.join(', ')}`),
];

const createParcelValidator = [
  body('name').trim().notEmpty().withMessage('Parcel name is required')
    .isLength({ max: 100 }).withMessage('Name must be under 100 characters'),
  ...parcelFields,
];

// PATCH is partial: a caller redrawing the boundary does not resend the name.
const updateParcelValidator = [
  body('name').optional().trim().notEmpty().withMessage('Parcel name cannot be empty')
    .isLength({ max: 100 }).withMessage('Name must be under 100 characters'),
  ...parcelFields,
];

const cropHistoryValidator = [
  body('cropName').trim().notEmpty().withMessage('Crop name is required'),
  body('season').optional().isIn(SEASONS).withMessage(`Season must be: ${SEASONS.join(', ')}`),
  body('year').optional().isInt({ min: 2000, max: 2100 }).withMessage('Valid year required'),
  body('yieldMds').optional().isFloat({ min: 0 }).withMessage('Yield must be positive'),
  body('notes').optional().trim().isLength({ max: 500 }),
];

module.exports = { createParcelValidator, updateParcelValidator, cropHistoryValidator };
