/**
 * Scheduled work for seasonal plans.
 *
 * Both functions are exported and run directly by the tests; the scheduler only
 * supplies the clock. Both must be safe to run twice — see src/jobs/index.js.
 */
const repo = require('../modules/plans/plan.repository');
const planService = require('../modules/plans/plan.service');
const { SUGGEST_WITHIN_DAYS, TASK_WINDOW_DAYS } = planService;
const { managersOfParcel } = require('../modules/parcels/parcel.access');
const { query } = require('../config/database');
const notifications = require('../modules/notifications/notification.service');

/**
 * FR5.5: an activity falling due within three days becomes a suggestion the
 * manager can confirm in one tap.
 *
 * A suggestion, not a task. The manager knows things the calendar does not — the
 * field is waterlogged, the tractor is out — and generating work automatically
 * would fill their list with things they then have to cancel.
 *
 * Idempotent through `suggested_at`, so a daily run does not nag about the same
 * irrigation three mornings running.
 */
async function suggestUpcomingActivities({ withinDays = SUGGEST_WITHIN_DAYS } = {}) {
  const due = await repo.findDueSoon(withinDays);
  const suggested = [];

  for (const activity of due) {
    // Conditional update: two overlapping runs cannot both claim the same row.
    if (!await repo.markSuggested(activity.id)) continue;

    const [{ rows: owner }, managers] = await Promise.all([
      query('SELECT owner_id FROM parcels WHERE id = $1', [activity.parcel_id]),
      managersOfParcel(activity.parcel_id),
    ]);

    await notifications.notifyMany(
      [...managers, owner[0]?.owner_id].filter(Boolean),
      'calendar_activity_due',
      {
        title: `${activity.parcel_name}: ${activity.title}`,
        body: `Due ${activity.scheduled_date} for the ${activity.crop_name} season. `
          + 'Confirm to create the task.',
        entityType: 'plan_activity',
        entityId: activity.id,
      },
    );
    suggested.push(activity.id);
  }
  return { due: due.length, suggested: suggested.length, ids: suggested };
}

/**
 * The rolling task window: every pending activity of a running season that comes
 * within TASK_WINDOW_DAYS becomes a task for the parcel's manager.
 *
 * The season's start makes the first fortnight's tasks (plan.service); this keeps
 * the window moving. A parcel with no manager is skipped - its activities stay
 * suggestions for the landowner (suggestUpcomingActivities) until someone is
 * there to do them.
 *
 * Idempotent through the activity claim in assignWindow: a second run, or one
 * overlapping a season start, finds nothing left to claim.
 */
async function assignUpcomingActivities({ withinDays = TASK_WINDOW_DAYS } = {}) {
  const due = await repo.findPendingWithin(withinDays);
  const plans = new Map();
  for (const activity of due) {
    if (!plans.has(activity.plan_id)) {
      plans.set(activity.plan_id, { id: activity.plan_id, parcel_id: activity.parcel_id });
    }
  }

  let created = 0;
  let unmanaged = 0;
  for (const plan of plans.values()) {
    const [managerId] = await managersOfParcel(plan.parcel_id);
    if (!managerId) { unmanaged += 1; continue; }
    created += await planService.assignWindow(plan, managerId, { withinDays });
  }
  return { due: due.length, plans: plans.size, created, unmanagedPlans: unmanaged };
}

/**
 * The activity kinds weather actually ruins.
 *
 * Moving a harvest out of a storm is sensible; moving a scouting walk is noise,
 * and a calendar that reshuffles itself for every forecast stops being trusted.
 */
const WEATHER_SENSITIVE = {
  heavy_rain: ['sowing', 'fertilisation', 'pest_control', 'harvest', 'irrigation'],
  storm:      ['sowing', 'fertilisation', 'pest_control', 'harvest', 'irrigation'],
  high_wind:  ['pest_control', 'fertilisation'],
  frost:      ['sowing'],
  heatwave:   ['fertilisation'],
};

/** How far past the alert day to look for a clear slot. */
const MAX_SHIFT_DAYS = 5;

const addDays = (isoDate, days) => {
  const d = new Date(`${isoDate}T00:00:00.000Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
};

/**
 * FR8.5 / ER30: move what the weather would spoil, and say so.
 *
 * Runs after the weather poller. Reads the alerts that module raised rather than
 * re-deriving them, so the calendar and the alert card never disagree about what
 * is coming.
 *
 * Idempotent through `reschedule_reason`: an activity already moved for weather
 * is left alone, so a half-hourly poll does not walk it down the calendar one day
 * at a time.
 *
 * [parcelIds] limits a run to those parcels (tests, so a run on the dev database
 * never moves other farms' activities); the scheduler leaves it out and covers all.
 */
async function rescheduleForWeather({ now = new Date(), parcelIds = null } = {}) {
  const today = now.toISOString().slice(0, 10);
  const { rows: alerts } = await query(
    `SELECT id, parcel_id, event_type, severity, forecast_date, headline
     FROM weather_alerts
     WHERE forecast_date >= $1::date
       AND ($2::uuid[] IS NULL OR parcel_id = ANY($2::uuid[]))
     ORDER BY forecast_date`,
    [today, parcelIds],
  );

  const moved = [];
  for (const alert of alerts) {
    const types = WEATHER_SENSITIVE[alert.event_type];
    if (!types) continue;

    const activities = await repo.findActivitiesInWindow(alert.parcel_id, {
      from: alert.forecast_date,
      to: alert.forecast_date,
      activityTypes: types,
    });

    for (const activity of activities) {
      // Already moved for weather once — leave it where the last run put it.
      if (activity.reschedule_reason) continue;

      // The first day after the alert with no alert of its own on this parcel.
      let target = null;
      for (let offset = 1; offset <= MAX_SHIFT_DAYS; offset += 1) {
        const candidate = addDays(alert.forecast_date, offset);
        const { rows: clash } = await query(
          `SELECT 1 FROM weather_alerts
           WHERE parcel_id = $1 AND forecast_date = $2::date`,
          [alert.parcel_id, candidate],
        );
        if (!clash.length) { target = candidate; break; }
      }
      // Nothing clear inside the window: leave it and let the alert card speak.
      // Shifting it somewhere equally bad would be movement, not a decision.
      if (!target) continue;

      const updated = await repo.rescheduleActivity(activity.id, {
        scheduledDate: target,
        reason: `Moved from ${activity.scheduled_date}: ${alert.headline}`,
      });
      if (!updated) continue;
      // Already a task: the manager's list must show the new day, not the old one.
      if (updated.task_id) {
        await require('../modules/tasks/task.service').moveAgentTaskDue(
          updated.task_id, new Date(`${target}T09:00:00.000Z`), updated.reschedule_reason);
      }

      const [{ rows: owner }, managers] = await Promise.all([
        query('SELECT owner_id, name FROM parcels WHERE id = $1', [alert.parcel_id]),
        managersOfParcel(alert.parcel_id),
      ]);
      await notifications.notifyMany(
        [...managers, owner[0]?.owner_id].filter(Boolean),
        'calendar_rescheduled',
        {
          title: `${activity.title} moved to ${target}`,
          body: `${owner[0]?.name || 'Your farm'}: ${alert.headline}.`,
          entityType: 'plan_activity',
          entityId: activity.id,
        },
      );
      moved.push({ activityId: activity.id, from: activity.scheduled_date, to: target });
    }
  }
  return { alerts: alerts.length, moved: moved.length, changes: moved };
}

module.exports = {
  suggestUpcomingActivities, assignUpcomingActivities, rescheduleForWeather,
  WEATHER_SENSITIVE, MAX_SHIFT_DAYS,
};
