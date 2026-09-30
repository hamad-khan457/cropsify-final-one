const { query, transaction } = require('../../config/database');

const PLAN_COLUMNS = `id, parcel_id, recommendation_id, crop_id, crop_name, season,
       sowing_date, harvest_date, area_acres, status, generated_from, warnings,
       created_by, created_at, updated_at`;

const ACTIVITY_COLUMNS = `id, plan_id, activity_type, title, details, stage, scheduled_date,
       original_date, reschedule_reason, status, task_id, suggested_at, sort_order,
       created_at, updated_at`;

const prefixed = (cols, alias) => cols
  .split(/,\s*/).map((c) => c.trim()).filter(Boolean).map((c) => `${alias}.${c}`).join(', ');

/**
 * Write the plan and all of its activities together.
 *
 * One transaction: a plan with half a season on it is worse than no plan, because
 * the missing half looks like work that was never scheduled rather than work that
 * failed to save.
 *
 * Returns null when the parcel already has a live plan — the partial unique index
 * decides that, not a read-then-write that two requests could both pass.
 */
async function createPlan(plan, activities) {
  return transaction(async (client) => {
    let created;
    try {
      const { rows } = await client.query(
        `INSERT INTO seasonal_plans
           (parcel_id, recommendation_id, crop_id, crop_name, season, sowing_date,
            harvest_date, area_acres, generated_from, warnings, created_by)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)
         RETURNING ${PLAN_COLUMNS}`,
        [plan.parcelId, plan.recommendationId ?? null, plan.cropId, plan.cropName,
         plan.season ?? null, plan.sowingDate, plan.harvestDate, plan.areaAcres ?? null,
         JSON.stringify(plan.generatedFrom ?? {}), JSON.stringify(plan.warnings ?? []),
         plan.createdBy ?? null],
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
  const { rows } = await query(`SELECT ${PLAN_COLUMNS} FROM seasonal_plans WHERE id = $1`, [id]);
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
                AND a.scheduled_date >= CURRENT_DATE) AS next_activity_date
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

async function markSuggested(id) {
  const { rows } = await query(
    `UPDATE plan_activities SET suggested_at = NOW(), updated_at = NOW()
     WHERE id = $1 AND suggested_at IS NULL
     RETURNING id`,
    [id],
  );
  return rows[0] || null;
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

module.exports = {
  createPlan, findPlanById, findActivePlan, findPlanByRecommendation, listPlans,
  activitiesForPlan, calendar, findActivityById, rescheduleActivity, setActivityStatus,
  markSuggested, setPlanStatus, findDueSoon, findActivitiesInWindow,
  PLAN_COLUMNS, ACTIVITY_COLUMNS,
};
