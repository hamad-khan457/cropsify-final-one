const repo = require('./plan.repository');
const { generatePlan, normaliseCalendar } = require('./plan.generator');
const { query } = require('../../config/database');
const { assertParcelAccess, accessibleParcelIds, managersOfParcel } = require('../parcels/parcel.access');
const notifications = require('../notifications/notification.service');
const { agroRequest, recommendToken } = require('../../utils/agro.client');

/** FR5.5: how far ahead an activity is turned into a task suggestion. */
const SUGGEST_WITHIN_DAYS = 3;

/**
 * How far ahead a running season's activities become tasks for the manager: on
 * the day the season starts, and then by the assign_activities job as each one
 * comes into range. Two weeks is enough to plan labour and buy inputs, short
 * enough that a weather reschedule rarely has to chase a task already made.
 */
const TASK_WINDOW_DAYS = 14;

const isoDay = (d) => d.toISOString().slice(0, 10);
const daysBetween = (fromIso, toIso) => Math.round(
  (Date.parse(`${toIso}T00:00:00Z`) - Date.parse(`${fromIso}T00:00:00Z`)) / 86400000);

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
 * The crop's own season steps for this province (agro service), or null.
 *
 * Null is the normal answer for many crops — no guide transcribed yet (the service
 * says 404) — and the generator then uses its generic schedule. A province with no
 * guide of its own is lent the Punjab one for the same crop (`fallback`), marked
 * `fallback_for`, which the generator labels on every step. The sowing window goes
 * along so a guide written for the crop's other season (spring maize for an
 * autumn crop) is not used. Best effort like
 * fetchCropDetail: a slow or failed service costs the crop-specific steps, never
 * the plan. A 404 does not count against the circuit breaker.
 */
async function fetchActivityTemplate(cropId, province, waterRegime, calendar) {
  if (!province) return null;
  const window = normaliseCalendar(calendar);
  const months = window?.sowing_start_month ? {
    sowing_from: String(window.sowing_start_month),
    sowing_to: String(window.sowing_end_month || window.sowing_start_month),
  } : {};
  try {
    const { data } = await agroRequest('GET', `/crops/${encodeURIComponent(cropId)}/activities`,
      { token: recommendToken(),
        query: { province, water_regime: waterRegime, fallback: 'true', ...months } });
    return data || null;
  } catch (err) {
    if (err.statusCode !== 404) {
      console.error('[plans] could not fetch activity template', cropId, province, err.message);
    }
    return null;
  }
}

/** Rainwater-only parcels are barani: an irrigated guide would schedule waterings they cannot give. */
const waterRegimeOf = (parcel) => (parcel.irrigation === 'rainwater' ? 'rainfed' : 'irrigated');

/**
 * One plan activity as a task, through the tasks module, so the assignment rules,
 * the lifecycle log and the notification behave exactly as for a task the
 * landowner typed out.
 */
async function taskForActivity(activity, parcelId, overrides = {}) {
  const taskService = require('../tasks/task.service');
  const task = await taskService.createAgentTask({
    parcelId,
    title: overrides.title || activity.title,
    instructions: overrides.instructions || activity.details,
    priority: overrides.priority || 'medium',
    source: 'calendar',
    dueAt: new Date(`${activity.scheduled_date}T09:00:00.000Z`),
    assignedTo: overrides.assignedTo || null,
  });
  const updated = await repo.setActivityStatus(activity.id, 'task_created', { taskId: task.id });
  return { task, activity: updated };
}

/**
 * Turn every pending activity of a running season due within the window into a
 * task for `managerId`. Each activity is claimed first, so this and the job can
 * run together without making two tasks for one activity.
 *
 * @returns {Promise<number>} tasks created
 */
async function assignWindow(plan, managerId, { withinDays = TASK_WINDOW_DAYS } = {}) {
  const due = await repo.findPendingWithin(withinDays, { planId: plan.id });
  let created = 0;
  for (const activity of due) {
    if (!await repo.claimForTask(activity.id)) continue;
    try {
      await taskForActivity(activity, plan.parcel_id, { assignedTo: managerId });
      created += 1;
    } catch (err) {
      console.error('[plans] could not create the task for activity', activity.id, err.message);
      await repo.releaseClaim(activity.id);
    }
  }
  return created;
}

/**
 * Turn an accepted recommendation into a dated season (FR2.12, ER12).
 *
 * With a manager on the parcel the season starts now: the next fortnight's
 * activities become their tasks. Without one it is saved as 'awaiting_manager'
 * and starts by itself when a manager joins (activateAwaitingPlan) — the app
 * tells the landowner so (`needsManager`).
 *
 * Called from recommendation.service after the acceptance is recorded. Never
 * throws into that path: the landowner's choice is saved either way, and a plan
 * that failed to generate can be regenerated. Losing the acceptance because the
 * calendar maths tripped would be the worse failure.
 *
 * @returns {Promise<{plan: object, activities: object[], needsManager: boolean,
 *                    tasksCreated: number}|null>}
 */
async function createFromRecommendation({ recommendation, cropId, userId, parcel }) {
  try {
    const existing = await repo.findPlanByRecommendation(recommendation.id);
    if (existing) {
      return { plan: existing, activities: await repo.activitiesForPlan(existing.id),
               needsManager: existing.status === 'awaiting_manager', tasksCreated: 0 };
    }

    const choice = (recommendation.result?.recommendations || [])
      .find((r) => r.crop_id === cropId);
    if (!choice) return null;

    const province = choice.calendar?.province || recommendation.result?.resolution?.province || null;
    const [crop, template] = await Promise.all([
      fetchCropDetail(cropId),
      fetchActivityTemplate(cropId, province, waterRegimeOf(parcel), choice.calendar),
    ]);
    const generated = generatePlan(choice, crop, {
      template,
      areaAcres: parcel.area_acres === null || parcel.area_acres === undefined
        ? null : Number(parcel.area_acres),
    });
    const managers = await managersOfParcel(parcel.id);
    const status = managers.length ? 'active' : 'awaiting_manager';

    const plan = await repo.createPlan({
      status,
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
      return { plan: null,
               conflict: 'A plan is already running or waiting for a manager on this parcel' };
    }

    if (status === 'awaiting_manager') {
      await notifications.notify(parcel.owner_id || userId, 'plan_awaiting_manager', {
        title: `Assign a manager to start ${choice.crop_name} on ${parcel.name}`,
        body: 'The season is planned. It starts automatically, with tasks for the next two '
          + 'weeks, as soon as a manager joins this parcel.',
        entityType: 'plan',
        entityId: plan.id,
      });
      return { plan, activities: await repo.activitiesForPlan(plan.id),
               needsManager: true, tasksCreated: 0 };
    }

    const tasksCreated = await assignWindow(plan, managers[0]);
    await notifications.notifyMany(managers, 'plan_started', {
      title: `Season planned: ${choice.crop_name} on ${parcel.name}`,
      body: `Sowing from ${generated.sowingDate}, harvest around ${generated.harvestDate}. `
        + `${tasksCreated} task(s) for the next two weeks are on your list.`,
      entityType: 'plan',
      entityId: plan.id,
    });

    return { plan, activities: await repo.activitiesForPlan(plan.id),
             needsManager: false, tasksCreated };
  } catch (err) {
    console.error('[plans] generation failed', err.message);
    return null;
  }
}

/**
 * A manager has just joined the parcel: start the season that was waiting for one.
 *
 * Called by the managers module after an assignment, an accepted invitation and a
 * registration that claimed one. Best effort, and it never throws: the manager's
 * access is already granted, and failing that because a plan could not start
 * would be the worse outcome. A plan whose sowing date has passed while it waited
 * moves forward by the delay, and says so.
 *
 * @returns {Promise<{plan: object, tasksCreated: number, shiftedDays: number}|null>}
 */
async function activateAwaitingPlan(parcelId, managerId, { today = new Date() } = {}) {
  try {
    const waiting = await repo.findAwaitingPlan(parcelId);
    if (!waiting) return null;

    const late = Math.max(0, daysBetween(waiting.sowing_date, isoDay(today)));
    const plan = await repo.activatePlan(waiting.id, late
      ? { shiftDays: late,
          reason: `Started ${late} day(s) after the planned sowing: the season waited for a manager` }
      : {});
    if (!plan) return null;   // started by a concurrent call

    const tasksCreated = await assignWindow(plan, managerId);
    const { rows } = await query('SELECT owner_id, name FROM parcels WHERE id = $1', [parcelId]);
    const parcelName = rows[0]?.name || 'the parcel';
    await notifications.notify(managerId, 'plan_started', {
      title: `Season started: ${plan.crop_name} on ${parcelName}`,
      body: `Sowing from ${plan.sowing_date}. ${tasksCreated} task(s) for the next two weeks `
        + 'are on your list.',
      entityType: 'plan',
      entityId: plan.id,
    });
    if (rows[0]?.owner_id) {
      await notifications.notify(rows[0].owner_id, 'plan_started', {
        title: `${plan.crop_name} on ${parcelName} has started`,
        body: late
          ? `Your manager has joined. The season was moved ${late} day(s) later to start today.`
          : 'Your manager has joined and has the first tasks.',
        entityType: 'plan',
        entityId: plan.id,
      });
    }
    return { plan, tasksCreated, shiftedDays: late };
  } catch (err) {
    console.error('[plans] could not start the waiting plan', parcelId, err.message);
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

  const managers = await managersOfParcel(activity.parcel_id);
  return taskForActivity(activity, activity.parcel_id, {
    ...overrides, assignedTo: overrides.assignedTo || managers[0] || null,
  });
}

async function abandonPlan(userId, planId) {
  const plan = await repo.findPlanById(planId);
  if (!plan) throw notFound();
  // Ending a season is the landowner's call, not a manager's.
  await assertParcelAccess(userId, plan.parcel_id, 'owner');
  // A season still waiting for its manager can be dropped too, freeing the parcel.
  if (!['active', 'awaiting_manager'].includes(plan.status)) {
    throw invalid('That season is already closed');
  }
  return repo.setPlanStatus(planId, 'abandoned');
}

const REPLAN_REASON = 'Crop changed by the landowner before sowing';

/**
 * Drop the accepted crop before the season starts, so the landowner can ask for
 * a new recommendation and accept another (the parcel holds one live plan).
 *
 * Only before sowing or irrigation (repo seasonStarted). After that the crop is
 * in the ground: changing the plan would leave the record saying something other
 * than what was planted, so the season has to be completed or abandoned instead.
 * The rule is checked here for a clear error and again inside the update, which
 * is what actually holds against a manager starting the sowing at the same time.
 *
 * The plan's open tasks are cancelled and their assignees told.
 */
async function replanPlan(userId, planId) {
  const plan = await repo.findPlanById(planId);
  if (!plan) throw notFound();
  await assertParcelAccess(userId, plan.parcel_id, 'owner');
  if (!['active', 'awaiting_manager'].includes(plan.status)) {
    throw invalid('That season is already closed', 'plan');
  }

  const started = Object.assign(
    invalid('Sowing or irrigation has already started on this season, so the crop can no '
      + 'longer be changed. Complete or abandon the season instead.', 'plan'),
    { statusCode: 409 },
  );
  if (plan.season_started) throw started;

  const result = await repo.replanForNewCrop(planId, { actorId: userId, reason: REPLAN_REASON });
  if (!result) throw started;

  for (const task of result.cancelledTasks) {
    if (!task.assigned_to || task.assigned_to === userId) continue;
    await notifications.notify(task.assigned_to, 'task_cancelled', {
      title: `Task cancelled: ${task.title}`,
      body: `The landowner changed the crop for this parcel before sowing. `
        + `${plan.crop_name} is no longer planned.`,
      entityType: 'task', entityId: task.id,
    });
  }
  return { plan: result.plan, cancelledTasks: result.cancelledTasks.length };
}

/**
 * Close a finished season and suggest what to grow next (FR2.14, M2 FE-4).
 *
 * The crop is recorded in the parcel's history in the same transaction, so the
 * rotation rules see it. The suggestion is best effort and after the commit: a
 * season that could not be suggested for is still closed, and the rotation job
 * retries the suggestion — a lost close cannot be retried that way.
 *
 * @returns the completed plan, or null when it was no longer active
 */
async function endSeason(planId, { closeReason = null } = {}) {
  const plan = await repo.completeSeason(planId, { closeReason });
  if (!plan) return null;
  try {
    await require('../recommendations/recommendation.service').suggestNextCrop(plan);
  } catch (err) {
    console.error('[plans] next-crop suggestion failed for plan', planId, err.message);
  }
  return plan;
}

async function completePlan(userId, planId) {
  const plan = await repo.findPlanById(planId);
  if (!plan) throw notFound();
  await assertParcelAccess(userId, plan.parcel_id, 'owner');
  if (plan.status !== 'active') throw invalid('That season is already closed');
  const completed = await endSeason(planId);
  if (!completed) throw invalid('That season is already closed');
  return completed;
}

/** How far either side of the plan's date a calendar watering counts as "the same one". */
const IRRIGATION_MATCH_DAYS = 7;

/**
 * Put a watering the irrigation plan chose (weather.service) on the season's
 * calendar as a task for the parcel's manager.
 *
 * The nearest watering already on the calendar is moved to the date rather than
 * a second one added beside it — two waterings three days apart would be the
 * calendar contradicting itself. If that one already has a task, the task's due
 * date moves with it, logged on the task.
 */
async function scheduleIrrigation(userId, args) {
  await assertParcelAccess(userId, args.parcelId, 'write');
  return scheduleIrrigationFor(args);
}

/**
 * The watering itself, for a caller already cleared: a person through
 * scheduleIrrigation() above, or the irrigation agent through
 * weather.service.scheduleIrrigationFor().
 */
async function scheduleIrrigationFor({
  planId, parcelId, date, title, instructions, reason, priority,
}) {
  const dueAt = new Date(`${date}T09:00:00.000Z`);
  const [existing] = await repo.irrigationsNear(planId, date, IRRIGATION_MATCH_DAYS);
  const overrides = { title, instructions, priority };

  if (existing) {
    const movedFrom = existing.scheduled_date === date ? null : existing.scheduled_date;
    let activity = existing;
    if (movedFrom) {
      activity = await repo.rescheduleActivity(existing.id, { scheduledDate: date, reason });
      if (!activity) throw invalid('That watering can no longer be moved', 'date');
    }
    if (existing.task_id) {
      const taskService = require('../tasks/task.service');
      if (movedFrom) await taskService.moveAgentTaskDue(existing.task_id, dueAt, reason);
      return { activity, taskId: existing.task_id, created: false, movedFrom };
    }
    if (!(await repo.claimForTask(existing.id))) {
      throw Object.assign(invalid('A task for this watering is being created already', 'date'),
                          { statusCode: 409 });
    }
    try {
      const { task, activity: updated } = await taskForActivity(
        { ...activity, scheduled_date: date }, parcelId, overrides);
      return { activity: updated, taskId: task.id, created: true, movedFrom };
    } catch (err) {
      await repo.releaseClaim(existing.id);
      throw err;
    }
  }

  const activity = await repo.insertActivity(planId, {
    activityType: 'irrigation', title, details: instructions, scheduledDate: date,
  });
  await repo.claimForTask(activity.id);
  const { task, activity: updated } = await taskForActivity(activity, parcelId, overrides);
  return { activity: updated, taskId: task.id, created: true, movedFrom: null };
}

module.exports = {
  createFromRecommendation, activateAwaitingPlan, assignWindow, taskForActivity,
  listPlans, getPlan, calendar,
  rescheduleActivity, setActivityStatus, createTaskFromActivity,
  abandonPlan, replanPlan, completePlan, endSeason, scheduleIrrigation, scheduleIrrigationFor,
  SUGGEST_WITHIN_DAYS, TASK_WINDOW_DAYS,
};
