const repo = require('./plan.repository');
const { generatePlan } = require('./plan.generator');
const { query } = require('../../config/database');
const { assertParcelAccess, accessibleParcelIds, managersOfParcel } = require('../parcels/parcel.access');
const notifications = require('../notifications/notification.service');
const { agroRequest, recommendToken } = require('../../utils/agro.client');

/** FR5.5: how far ahead an activity is turned into a task suggestion. */
const SUGGEST_WITHIN_DAYS = 3;

function notFound(what = 'Plan') {
  return Object.assign(new Error(`${what} not found`), { statusCode: 404 });
}

function invalid(message, field) {
  const err = new Error(message);
  err.statusCode = 422;
  if (field) err.errors = [{ field, message }];
  return err;
}

/**
 * The crop's stage lengths, for the schedule.
 *
 * Best effort: the recommendation snapshot already carries the growing period and
 * the calendar, so a failure here costs precision in the stage boundaries and
 * nothing else. The generator says so in its warnings rather than refusing to
 * produce a plan because the agro service was slow.
 */
async function fetchCropDetail(cropId) {
  try {
    // agroRequest prefixes '/api/v1' verbatim, so the path needs its own leading
    // slash; and it resolves { status, data } — the crop is `data`.
    const { data } = await agroRequest('GET', `/crops/${encodeURIComponent(cropId)}`,
                                       { token: recommendToken() });
    return data || {};
  } catch (err) {
    console.error('[plans] could not fetch crop detail', cropId, err.message);
    return {};
  }
}

/**
 * Turn an accepted recommendation into a dated season (FR2.12, ER12).
 *
 * Called from recommendation.service after the acceptance is recorded. Never
 * throws into that path: the landowner's choice is saved either way, and a plan
 * that failed to generate can be regenerated. Losing the acceptance because the
 * calendar maths tripped would be the worse failure.
 *
 * @returns {Promise<{plan: object, activities: object[]}|null>}
 */
async function createFromRecommendation({ recommendation, cropId, userId, parcel }) {
  try {
    const existing = await repo.findPlanByRecommendation(recommendation.id);
    if (existing) {
      return { plan: existing, activities: await repo.activitiesForPlan(existing.id) };
    }

    const choice = (recommendation.result?.recommendations || [])
      .find((r) => r.crop_id === cropId);
    if (!choice) return null;

    const crop = await fetchCropDetail(cropId);
    const generated = generatePlan(choice, crop, {
      areaAcres: parcel.area_acres === null || parcel.area_acres === undefined
        ? null : Number(parcel.area_acres),
    });

    const plan = await repo.createPlan({
      parcelId: parcel.id,
      recommendationId: recommendation.id,
      cropId,
      cropName: choice.crop_name,
      season: choice.season,
      sowingDate: generated.sowingDate,
      harvestDate: generated.harvestDate,
      areaAcres: parcel.area_acres,
      generatedFrom: generated.generatedFrom,
      warnings: generated.warnings,
      createdBy: userId,
    }, generated.activities);

    // The parcel already has a live plan. The landowner has to close that season
    // before starting another, and doing it silently for them would be wrong.
    if (!plan) {
      return { plan: null, conflict: 'A plan is already running on this parcel' };
    }

    const managers = await managersOfParcel(parcel.id);
    await notifications.notifyMany(managers, 'calendar_activity_due', {
      title: `Season planned: ${choice.crop_name} on ${parcel.name}`,
      body: `Sowing from ${generated.sowingDate}, harvest around ${generated.harvestDate}.`,
      entityType: 'plan',
      entityId: plan.id,
    });

    return { plan, activities: await repo.activitiesForPlan(plan.id) };
  } catch (err) {
    console.error('[plans] generation failed', err.message);
    return null;
  }
}

// ---------------------------------------------------------------------------
// Reads
// ---------------------------------------------------------------------------

async function listPlans(userId, filters) {
  let parcelIds = await accessibleParcelIds(userId);
  if (filters.parcelId) {
    await assertParcelAccess(userId, filters.parcelId, 'read');
    parcelIds = [filters.parcelId];
  }
  return repo.listPlans(parcelIds, filters);
}

async function getPlan(userId, planId) {
  const plan = await repo.findPlanById(planId);
  if (!plan) throw notFound();
  await assertParcelAccess(userId, plan.parcel_id, 'read');
  return { plan, activities: await repo.activitiesForPlan(planId) };
}

async function calendar(userId, filters) {
  let parcelIds = await accessibleParcelIds(userId);
  if (filters.parcelId) {
    await assertParcelAccess(userId, filters.parcelId, 'read');
    parcelIds = [filters.parcelId];
  }
  return repo.calendar(parcelIds, filters);
}

/** The activity plus the caller's access to the parcel behind it. */
async function loadActivity(userId, activityId, capability = 'write') {
  const activity = await repo.findActivityById(activityId);
  if (!activity) throw notFound('Activity');
  const access = await assertParcelAccess(userId, activity.parcel_id, capability);
  return { activity, access };
}

// ---------------------------------------------------------------------------
// Changing the plan
// ---------------------------------------------------------------------------

async function rescheduleActivity(userId, activityId, { scheduledDate, reason }) {
  const { activity } = await loadActivity(userId, activityId);
  if (activity.plan_status !== 'active') {
    throw invalid('That season is closed');
  }
  if (!reason || !reason.trim()) {
    // The original date is kept forever; without a reason the difference between
    // plan and reality is visible but unexplained, which helps nobody.
    throw invalid('Say why this is moving', 'reason');
  }

  const updated = await repo.rescheduleActivity(activityId, {
    scheduledDate, reason: reason.trim(),
  });
  if (!updated) throw invalid('That activity can no longer be moved');
  return updated;
}

async function setActivityStatus(userId, activityId, status) {
  const { activity } = await loadActivity(userId, activityId);
  if (activity.status === 'done' && status === 'done') return activity;
  const updated = await repo.setActivityStatus(activityId, status);
  if (!updated) throw notFound('Activity');
  return updated;
}

/**
 * FR5.5: turn a suggested activity into real work, in one tap.
 *
 * The task is created through the tasks module rather than inserted here, so the
 * assignment rules, the lifecycle log and the notification all behave exactly as
 * they do for a task the landowner typed out.
 */
async function createTaskFromActivity(userId, activityId, overrides = {}) {
  const { activity } = await loadActivity(userId, activityId);
  if (activity.task_id) {
    throw invalid('A task has already been created for this activity');
  }
  if (activity.plan_status !== 'active') throw invalid('That season is closed');

  const taskService = require('../tasks/task.service');
  const managers = await managersOfParcel(activity.parcel_id);

  const task = await taskService.createAgentTask({
    parcelId: activity.parcel_id,
    title: overrides.title || activity.title,
    instructions: overrides.instructions || activity.details,
    priority: overrides.priority || 'medium',
    source: 'calendar',
    dueAt: new Date(`${activity.scheduled_date}T09:00:00.000Z`),
    assignedTo: overrides.assignedTo || managers[0] || null,
  });

  const updated = await repo.setActivityStatus(activityId, 'task_created', { taskId: task.id });
  return { task, activity: updated };
}

async function abandonPlan(userId, planId) {
  const plan = await repo.findPlanById(planId);
  if (!plan) throw notFound();
  // Ending a season is the landowner's call, not a manager's.
  await assertParcelAccess(userId, plan.parcel_id, 'owner');
  if (plan.status !== 'active') throw invalid('That season is already closed');
  return repo.setPlanStatus(planId, 'abandoned');
}

async function completePlan(userId, planId) {
  const plan = await repo.findPlanById(planId);
  if (!plan) throw notFound();
  await assertParcelAccess(userId, plan.parcel_id, 'owner');
  if (plan.status !== 'active') throw invalid('That season is already closed');
  return repo.setPlanStatus(planId, 'completed');
}

module.exports = {
  createFromRecommendation, listPlans, getPlan, calendar,
  rescheduleActivity, setActivityStatus, createTaskFromActivity,
  abandonPlan, completePlan,
  SUGGEST_WITHIN_DAYS,
};
