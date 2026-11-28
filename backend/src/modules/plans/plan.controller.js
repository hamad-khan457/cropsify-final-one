const service = require('./plan.service');
const { success } = require('../../utils/response.utils');

async function list(req, res, next) {
  try {
    const plans = await service.listPlans(req.user.sub, {
      parcelId: req.query.parcelId, status: req.query.status,
    });
    return success(res, { plans }, 'Seasonal plans fetched');
  } catch (err) { next(err); }
}

async function getOne(req, res, next) {
  try {
    const { plan, activities } = await service.getPlan(req.user.sub, req.params.id);
    return success(res, { plan, activities }, 'Seasonal plan fetched');
  } catch (err) { next(err); }
}

async function calendar(req, res, next) {
  try {
    const activities = await service.calendar(req.user.sub, {
      parcelId: req.query.parcelId,
      from: req.query.from,
      to: req.query.to,
      status: req.query.status,
    });
    return success(res, { activities }, 'Crop calendar fetched');
  } catch (err) { next(err); }
}

async function rescheduleActivity(req, res, next) {
  try {
    const activity = await service.rescheduleActivity(req.user.sub, req.params.id, {
      scheduledDate: req.body.scheduledDate, reason: req.body.reason,
    });
    return success(res, { activity }, 'Activity moved');
  } catch (err) { next(err); }
}

async function setActivityStatus(req, res, next) {
  try {
    const activity = await service.setActivityStatus(req.user.sub, req.params.id,
                                                     req.body.status);
    return success(res, { activity }, 'Activity updated');
  } catch (err) { next(err); }
}

async function createTask(req, res, next) {
  try {
    const { task, activity } = await service.createTaskFromActivity(req.user.sub,
                                                                   req.params.id, req.body);
    return success(res, { task, activity }, 'Task created from the calendar', 201);
  } catch (err) { next(err); }
}

async function abandon(req, res, next) {
  try {
    const plan = await service.abandonPlan(req.user.sub, req.params.id);
    return success(res, { plan }, 'Season abandoned');
  } catch (err) { next(err); }
}

async function replan(req, res, next) {
  try {
    const { plan, cancelledTasks } = await service.replanPlan(req.user.sub, req.params.id);
    return success(res, { plan, cancelledTasks }, 'Plan withdrawn - choose a new crop');
  } catch (err) { next(err); }
}

async function complete(req, res, next) {
  try {
    const plan = await service.completePlan(req.user.sub, req.params.id);
    return success(res, { plan }, 'Season completed');
  } catch (err) { next(err); }
}

module.exports = {
  list, getOne, calendar, rescheduleActivity, setActivityStatus, createTask,
  abandon, replan, complete,
};
