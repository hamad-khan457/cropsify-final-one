const { query, transaction } = require('../../config/database');

const PLAN_COLUMNS = `id, parcel_id, recommendation_id, crop_id, crop_name, season,
       sowing_date, harvest_date, area_acres, status, generated_from, warnings,
       created_by, activated_at, close_reason, created_at, updated_at`;

const ACTIVITY_COLUMNS = `id, plan_id, activity_type, title, details, stage, scheduled_date,
       original_date, reschedule_reason, status, task_id, suggested_at, sort_order,
       created_at, updated_at`;

const prefixed = (cols, alias) => cols
  .split(/,\s*/).map((c) => c.trim()).filter(Boolean).map((c) => `${alias}.${c}`).join(', ');

/** The task states that mean someone has begun the work. */
const WORK_BEGUN = `('in_progress','done','pending_review','approved','needs_redo')`;

/**
 * True once the season is in the ground: a sowing or irrigation activity marked
 * done, or the task made from one picked up by the manager. Until then the crop
 * can still be changed (replanForNewCrop); after it, the season can only be
 * completed or abandoned. Reading the task as well as the activity matters,
 * because finishing a task does not mark its activity done.
 */
const seasonStarted = (planAlias) => `EXISTS (
  SELECT 1 FROM plan_activities sa
  LEFT JOIN tasks st ON st.id = sa.task_id
  WHERE sa.plan_id = ${planAlias}.id
    AND sa.activity_type IN ('sowing','irrigation')
    AND (sa.status = 'done' OR st.status IN ${WORK_BEGUN}))`;

/**
 * Write the plan and all of its activities together.
 *
 * One transaction: a plan with half a season on it is worse than no plan, because
 * the missing half looks like work that was never scheduled rather than work that
 * failed to save.
 *
 * Returns null when the parcel already has a live plan (active or waiting for its
 * manager) — the partial unique index decides that, not a read-then-write that two
 * requests could both pass.
 *
 * `plan.status` is 'active' (the default) or 'awaiting_manager'.
 */
async function createPlan(plan, activities) {
  return transaction(async (client) => {
    let created;
    try {
      const status = plan.status || 'active';
      const { rows } = await client.query(
        `INSERT INTO seasonal_plans
           (parcel_id, recommendation_id, crop_id, crop_name, season, sowing_date,
            harvest_date, area_acres, generated_from, warnings, created_by, status,
            activated_at)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12::text,
                 CASE WHEN $12::text = 'active' THEN NOW() END)
         RETURNING ${PLAN_COLUMNS}`,
        [plan.parcelId, plan.recommendationId ?? null, plan.cropId, plan.cropName,
         plan.season ?? null, plan.sowingDate, plan.harvestDate, plan.areaAcres ?? null,
         JSON.stringify(plan.generatedFrom ?? {}), JSON.stringify(plan.warnings ?? []),
         plan.createdBy ?? null, status],
      );
      created = rows[0];
    } catch (err) {
      // 23505: one of the partial unique indexes — an active plan on this parcel,
      // or this recommendation already accepted.
      if (err.code === '23505') return null;
      throw err;
    }

    for (const a of activities) {
      await client.query(
        `INSERT INTO plan_activities
           (plan_id, activity_type, title, details, stage, scheduled_date, original_date,
            sort_order)
         VALUES ($1,$2,$3,$4,$5,$6,$6,$7)`,
        [created.id, a.activityType, a.title, a.details ?? null, a.stage ?? null,
         a.scheduledDate, a.sortOrder ?? 0],
      );
    }
    return created;
  });
}

async function findPlanById(id) {
  const { rows } = await query(
    `SELECT ${prefixed(PLAN_COLUMNS, 'p')}, ${seasonStarted('p')} AS season_started
     FROM seasonal_plans p WHERE p.id = $1`,
    [id],
  );
  return rows[0] || null;
}

async function findActivePlan(parcelId) {
  const { rows } = await query(
    `SELECT ${PLAN_COLUMNS} FROM seasonal_plans
     WHERE parcel_id = $1 AND status = 'active'`,
    [parcelId],
  );
  return rows[0] || null;
}

async function findAwaitingPlan(parcelId) {
  const { rows } = await query(
    `SELECT ${PLAN_COLUMNS} FROM seasonal_plans
     WHERE parcel_id = $1 AND status = 'awaiting_manager'`,
    [parcelId],
  );
  return rows[0] || null;
}

/**
 * Start a plan that was waiting for its manager.
 *
 * Conditional on the status, so two managers arriving together (an assignment and
 * a registration claiming an invitation) start it once. A start later than the
 * planned sowing moves the plan and every activity still to do by `shiftDays`,
 * keeping their spacing, and says why on each; `original_date` keeps the plan as
 * it was first laid out.
 */
async function activatePlan(id, { shiftDays = 0, reason = null } = {}) {
  return transaction(async (client) => {
    const { rows } = await client.query(
      `UPDATE seasonal_plans
       SET status = 'active', activated_at = NOW(), updated_at = NOW(),
           sowing_date  = sowing_date  + $2::int,
           harvest_date = harvest_date + $2::int,
           warnings = CASE WHEN $3::text IS NULL THEN warnings
                           ELSE warnings || jsonb_build_array($3::text) END
       WHERE id = $1 AND status = 'awaiting_manager'
       RETURNING ${PLAN_COLUMNS}`,
      [id, shiftDays, reason],
    );
    if (!rows[0]) return null;
    if (shiftDays) {
      await client.query(
        `UPDATE plan_activities
         SET scheduled_date = scheduled_date + $2::int, reschedule_reason = $3,
             updated_at = NOW()
         WHERE plan_id = $1 AND status = 'pending'`,
        [id, shiftDays, reason],
      );
    }
    return rows[0];
  });
}

async function findPlanByRecommendation(recommendationId) {
  const { rows } = await query(
    `SELECT ${PLAN_COLUMNS} FROM seasonal_plans WHERE recommendation_id = $1`,
    [recommendationId],
  );
  return rows[0] || null;
}

async function listPlans(parcelIds, { parcelId, status } = {}) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT ${prefixed(PLAN_COLUMNS, 'p')}, pc.name AS parcel_name,
            (SELECT COUNT(*)::int FROM plan_activities a WHERE a.plan_id = p.id)
              AS activity_count,
            (SELECT COUNT(*)::int FROM plan_activities a
              WHERE a.plan_id = p.id AND a.status = 'done') AS activities_done,
            (SELECT MIN(a.scheduled_date) FROM plan_activities a
              WHERE a.plan_id = p.id AND a.status = 'pending'
                AND a.scheduled_date >= CURRENT_DATE) AS next_activity_date,
            ${seasonStarted('p')} AS season_started
     FROM seasonal_plans p
     JOIN parcels pc ON pc.id = p.parcel_id
     WHERE p.parcel_id = ANY($1::uuid[])
       AND ($2::uuid IS NULL OR p.parcel_id = $2)
       AND ($3::text IS NULL OR p.status = $3)
     ORDER BY p.created_at DESC`,
    [parcelIds, parcelId ?? null, status ?? null],
  );
  return rows;
}

async function activitiesForPlan(planId) {
  const { rows } = await query(
    `SELECT ${ACTIVITY_COLUMNS} FROM plan_activities
     WHERE plan_id = $1 ORDER BY scheduled_date, sort_order`,
    [planId],
  );
  return rows;
}

/** The calendar view: activities across every plan the caller can reach. */
async function calendar(parcelIds, { parcelId, from, to, status } = {}) {
  if (!parcelIds.length) return [];
  const { rows } = await query(
    `SELECT ${prefixed(ACTIVITY_COLUMNS, 'a')},
            p.parcel_id, p.crop_name, p.season, pc.name AS parcel_name
     FROM plan_activities a
     JOIN seasonal_plans p ON p.id = a.plan_id
     JOIN parcels pc       ON pc.id = p.parcel_id
     WHERE p.parcel_id = ANY($1::uuid[])
       AND p.status = 'active'
       AND ($2::uuid IS NULL OR p.parcel_id = $2)
       AND ($3::date IS NULL OR a.scheduled_date >= $3)
       AND ($4::date IS NULL OR a.scheduled_date <= $4)
       AND ($5::text IS NULL OR a.status = $5)
     ORDER BY a.scheduled_date, a.sort_order`,
    [parcelIds, parcelId ?? null, from ?? null, to ?? null, status ?? null],
  );
  return rows;
}

async function findActivityById(id) {
  const { rows } = await query(
    `SELECT ${prefixed(ACTIVITY_COLUMNS, 'a')}, p.parcel_id, p.crop_name, p.status AS plan_status
     FROM plan_activities a
     JOIN seasonal_plans p ON p.id = a.plan_id
     WHERE a.id = $1`,
    [id],
  );
  return rows[0] || null;
}

/**
 * Move an activity. `original_date` is never touched, so the difference between
 * what was planned and what happened stays visible.
 */
async function rescheduleActivity(id, { scheduledDate, reason }) {
  const { rows } = await query(
    `UPDATE plan_activities
     SET scheduled_date = $2, reschedule_reason = $3, updated_at = NOW()
     WHERE id = $1 AND status IN ('pending','task_created')
     RETURNING ${ACTIVITY_COLUMNS}`,
    [id, scheduledDate, reason ?? null],
  );
  return rows[0] || null;
}

async function setActivityStatus(id, status, { taskId } = {}) {
  const { rows } = await query(
    `UPDATE plan_activities
     SET status = $2, task_id = COALESCE($3, task_id), updated_at = NOW()
     WHERE id = $1
     RETURNING ${ACTIVITY_COLUMNS}`,
    [id, status, taskId ?? null],
  );
  return rows[0] || null;
}

/**
 * Claim a pending activity for task creation. Conditional, so the job and a
 * plan start running together cannot both make a task for it.
 */
async function claimForTask(id) {
  const { rows } = await query(
    `UPDATE plan_activities SET status = 'task_created', updated_at = NOW()
     WHERE id = $1 AND status = 'pending' AND task_id IS NULL
     RETURNING id`,
    [id],
  );
  return rows[0] || null;
}

/** Undo a claim whose task could not be created, so the next run tries again. */
async function releaseClaim(id) {
  await query(
    `UPDATE plan_activities SET status = 'pending', updated_at = NOW()
     WHERE id = $1 AND status = 'task_created' AND task_id IS NULL`,
    [id],
  );
}

async function markSuggested(id) {
  const { rows } = await query(
    `UPDATE plan_activities SET suggested_at = NOW(), updated_at = NOW()
     WHERE id = $1 AND suggested_at IS NULL
     RETURNING id`,
    [id],
  );
  return rows[0] || null;
}

/**
 * End a live plan that has not started, so another crop can be planned on the
 * parcel, and call off the tasks it had already handed out.
 *
 * One transaction, and the "not started" rule is part of the UPDATE itself: the
 * plan's tasks are locked first, so a manager starting the sowing task at the
 * same moment either lands before this (and it refuses) or waits for it. The
 * tasks are cancelled, never deleted — anything a manager did on one stays on
 * the record — and the parcel's active crop is cleared, since nothing grows there
 * now.
 *
 * Returns null when the plan is not live or the season has started.
 *
 * @returns {Promise<{plan: object, cancelledTasks: object[]}|null>}
 */
async function replanForNewCrop(id, { actorId, reason }) {
  return transaction(async (client) => {
    await client.query(
      `SELECT t.id FROM tasks t
       JOIN plan_activities a ON a.task_id = t.id
       WHERE a.plan_id = $1
       FOR UPDATE OF t`,
      [id],
    );

    const { rows } = await client.query(
      `UPDATE seasonal_plans p
       SET status = 'abandoned', close_reason = $2, updated_at = NOW()
       WHERE p.id = $1 AND p.status IN ('active','awaiting_manager')
         AND NOT ${seasonStarted('p')}
       RETURNING ${prefixed(PLAN_COLUMNS, 'p')}`,
      [id, reason],
    );
    const plan = rows[0];
    if (!plan) return null;

    const { rows: cancelledTasks } = await client.query(
      `UPDATE tasks t
       SET status = 'cancelled', updated_at = NOW()
       FROM plan_activities a, tasks before
       WHERE a.plan_id = $1 AND a.task_id = t.id AND before.id = t.id
         AND t.status NOT IN ('approved','cancelled')
       RETURNING t.id, t.title, t.assigned_to, before.status AS from_status`,
      [id],
    );
    for (const task of cancelledTasks) {
      await client.query(
        `INSERT INTO task_events (task_id, actor_id, action, from_status, to_status, note)
         VALUES ($1,$2,'status_changed',$3,'cancelled',$4)`,
        [task.id, actorId, task.from_status, reason],
      );
    }

    await client.query(
      `UPDATE parcels SET active_crop = NULL, updated_at = NOW() WHERE id = $1`,
      [plan.parcel_id],
    );
    return { plan, cancelledTasks };
  });
}

async function setPlanStatus(id, status) {
  const { rows } = await query(
    `UPDATE seasonal_plans SET status = $2, updated_at = NOW()
     WHERE id = $1 RETURNING ${PLAN_COLUMNS}`,
    [id, status],
  );
  return rows[0] || null;
}

/**
 * FR5.5 / ER-equivalent: pending activities falling due within `days`, not yet
 * suggested and not yet turned into a task.
 */
async function findDueSoon(days) {
  const { rows } = await query(
    `SELECT ${prefixed(ACTIVITY_COLUMNS, 'a')},
            p.parcel_id, p.crop_name, pc.name AS parcel_name
     FROM plan_activities a
     JOIN seasonal_plans p ON p.id = a.plan_id AND p.status = 'active'
     JOIN parcels pc       ON pc.id = p.parcel_id AND pc.is_active
     WHERE a.status = 'pending'
       AND a.suggested_at IS NULL
       AND a.scheduled_date BETWEEN CURRENT_DATE AND CURRENT_DATE + ($1::int)
     ORDER BY a.scheduled_date`,
    [days],
  );
  return rows;
}

/**
 * Pending activities of live plans falling due within `days` (and up to a week
 * overdue), for the rolling task window. `planId` narrows it to one plan.
 */
async function findPendingWithin(days, { planId } = {}) {
  const { rows } = await query(
    `SELECT ${prefixed(ACTIVITY_COLUMNS, 'a')},
            p.parcel_id, p.crop_name, pc.name AS parcel_name
     FROM plan_activities a
     JOIN seasonal_plans p ON p.id = a.plan_id AND p.status = 'active'
     JOIN parcels pc       ON pc.id = p.parcel_id AND pc.is_active
     WHERE a.status = 'pending'
       AND a.task_id IS NULL
       AND a.scheduled_date BETWEEN CURRENT_DATE - 7 AND CURRENT_DATE + ($1::int)
       AND ($2::uuid IS NULL OR a.plan_id = $2)
     ORDER BY a.scheduled_date, a.sort_order`,
    [days, planId ?? null],
  );
  return rows;
}

/**
 * Pending activities inside a weather alert's window, for FR8.5 / ER30.
 * Only the kinds weather actually ruins — moving a harvest out of a storm is
 * sensible, moving a scouting walk is noise.
 */
async function findActivitiesInWindow(parcelId, { from, to, activityTypes }) {
  const { rows } = await query(
    `SELECT ${prefixed(ACTIVITY_COLUMNS, 'a')}, p.parcel_id, p.crop_name
     FROM plan_activities a
     JOIN seasonal_plans p ON p.id = a.plan_id AND p.status = 'active'
     WHERE p.parcel_id = $1
       AND a.status IN ('pending','task_created')
       AND a.scheduled_date BETWEEN $2 AND $3
       AND ($4::text[] IS NULL OR a.activity_type = ANY($4))
     ORDER BY a.scheduled_date`,
    [parcelId, from, to, activityTypes ?? null],
  );
  return rows;
}

/**
 * The season's live waterings within `days` of `date`, nearest first — the one
 * an irrigation-plan date should move rather than add beside.
 */
async function irrigationsNear(planId, date, days) {
  const { rows } = await query(
    `SELECT ${prefixed(ACTIVITY_COLUMNS, 'a')}, p.parcel_id, p.crop_name
     FROM plan_activities a
     JOIN seasonal_plans p ON p.id = a.plan_id AND p.status = 'active'
     WHERE a.plan_id = $1 AND a.activity_type = 'irrigation'
       AND a.status IN ('pending','task_created')
       AND a.scheduled_date BETWEEN $2::date - $3::int AND $2::date + $3::int
     ORDER BY ABS(a.scheduled_date - $2::date), a.scheduled_date`,
    [planId, date, days],
  );
  return rows;
}

/** One activity added to a running season — a watering the irrigation plan asked for. */
async function insertActivity(planId, { activityType, title, details, stage, scheduledDate }) {
  const { rows } = await query(
    `INSERT INTO plan_activities
       (plan_id, activity_type, title, details, stage, scheduled_date, original_date, sort_order)
     SELECT $1, $2, $3, $4, $5, $6, $6, COALESCE(MAX(sort_order) + 1, 0)
     FROM plan_activities WHERE plan_id = $1
     RETURNING ${ACTIVITY_COLUMNS}`,
    [planId, activityType, title, details ?? null, stage ?? null, scheduledDate],
  );
  return rows[0];
}

/**
 * End a season (FR2.14): the plan is completed, its crop goes into the parcel's
 * cultivation history, and the parcel no longer says it is growing it. One
 * transaction, conditional on the plan still being active, so the job and the
 * landowner closing the same season at once record the crop once.
 *
 * @returns the completed plan, or null when it was not active
 */
async function completeSeason(id, { closeReason = null } = {}) {
  return transaction(async (client) => {
    const { rows } = await client.query(
      `UPDATE seasonal_plans
       SET status = 'completed', close_reason = COALESCE($2, close_reason), updated_at = NOW()
       WHERE id = $1 AND status = 'active'
       RETURNING ${PLAN_COLUMNS}`,
      [id, closeReason],
    );
    const plan = rows[0];
    if (!plan) return null;

    // The season's harvest year, which is how crop_history and the rotation
    // rules count seasons: a Rabi crop sown in November is the next year's.
    await client.query(
      `INSERT INTO crop_history (parcel_id, crop_name, season, year, notes)
       VALUES ($1, $2,
               CASE WHEN $3::text IN ('rabi','kharif','zaid') THEN $3::text END,
               EXTRACT(YEAR FROM COALESCE($4::date, CURRENT_DATE))::smallint,
               'Recorded when the season was completed')`,
      [plan.parcel_id, plan.crop_name, plan.season, plan.harvest_date],
    );
    await client.query(
      `UPDATE parcels SET active_crop = NULL, updated_at = NOW()
       WHERE id = $1 AND LOWER(TRIM(active_crop)) = LOWER(TRIM($2))`,
      [plan.parcel_id, plan.crop_name],
    );
    return plan;
  });
}

/**
 * Seasons that are over in fact but still open on paper: the harvest is marked
 * done, or the planned harvest date is more than `graceDays` behind us.
 */
async function findFinishedSeasons(graceDays, { parcelIds = null } = {}) {
  const { rows } = await query(
    `SELECT ${prefixed(PLAN_COLUMNS, 'p')}
     FROM seasonal_plans p
     JOIN parcels pc ON pc.id = p.parcel_id AND pc.is_active
     WHERE p.status = 'active'
       AND (p.harvest_date < CURRENT_DATE - ($1::int)
            OR EXISTS (SELECT 1 FROM plan_activities a
                       WHERE a.plan_id = p.id AND a.activity_type = 'harvest'
                         AND a.status = 'done'))
       AND ($2::uuid[] IS NULL OR p.parcel_id = ANY($2))
     ORDER BY p.harvest_date`,
    [graceDays, parcelIds],
  );
  return rows;
}

module.exports = {
  createPlan, findPlanById, findActivePlan, findAwaitingPlan, activatePlan,
  findPlanByRecommendation, listPlans, activitiesForPlan, calendar, findActivityById,
  rescheduleActivity, setActivityStatus, claimForTask, releaseClaim, markSuggested,
  setPlanStatus, replanForNewCrop, findDueSoon, findPendingWithin, findActivitiesInWindow,
  irrigationsNear, insertActivity, completeSeason, findFinishedSeasons,
  PLAN_COLUMNS, ACTIVITY_COLUMNS,
};
