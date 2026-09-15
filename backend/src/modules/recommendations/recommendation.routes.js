const { Router } = require('express');
const controller = require('./recommendation.controller');
const {
  createRecommendationValidator,
  recommendationIdValidator,
  acceptRecommendationValidator,
  listRecommendationsValidator,
} = require('./recommendation.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { authorize } = require('../../middleware/role.middleware');

const router = Router();

// Crop recommendation is a landowner feature: managers, workers and admins get 403.
router.use(authenticate, authorize('landowner'));

router.post('/',           createRecommendationValidator, validate, controller.create);
router.get('/',            listRecommendationsValidator,  validate, controller.list);
router.get('/:id',         recommendationIdValidator,     validate, controller.getOne);
router.post('/:id/accept', acceptRecommendationValidator, validate, controller.accept);

module.exports = router;
