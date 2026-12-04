/**
 * Scheduled work for tasks: escalation and recurrence.
 *
 * Both functions are exported and run directly by the tests. Nothing here knows
 * about timers — the scheduler calls these, so the logic can be tested without
 * waiting for a clock.
 *
 * Both must be safe to run twice. A job that fires again after a restart, or
 * overlaps with a slow previous run, must not escalate the same task a second
 * time or produce two copies of tomorrow's irrigation.
 */
const repo = require('../modules/tasks/task.repository');
const { ESCALATION_GRACE_HOURS } = require('../modules/tasks/task.service');
const { query } = require('../config/database');
const notifications = require('../modules/notifications/notification.service');
const agentTriggers = require('../modules/agents/agents.triggers');

/**
 * FR5.5 / ER15: a task more than 24 hours past due is flagged and the landowner
 * is told, because the manager has evidently not acted on their own notification.
 *
 * Idempotent through `escalated_at`: the query only selects rows where it is
 * null, and marking it is a conditional update, so two overlapping runs cannot
 * both claim the same task.
 */
async function escalateOverdueTasks({ graceHours = ESCALATION_GRACE_HOURS } = {}) {
  const candidates = await repo.findEscalatable(graceHours);
  const escalated = [];

  for (const task of candidates) {
    const claimed = await repo.markEscalated(task.id);
    if (!claimed) continue; // another run got there first

    await repo.addEvent(task.id, {
      actorId: null,
      action: 'escalated',
      fromStatus: task.status,
      toStatus: task.status,
      note: `Overdue by more than ${graceHours} hours`,
    });

    const { rows } = await query('SELECT owner_id, name FROM parcels WHERE id = $1',
                                 [task.parcel_id]);
    await notifications.notifyMany(
      [rows[0]?.owner_id, task.assigned_to].filter(Boolean),
      'task_escalated',
      {
        title: `Overdue: ${task.title}`,
        body: `Still ${task.status.replace('_', ' ')} on ${rows[0]?.name || 'a parcel'}, `
              + `${graceHours}+ hours past its deadline.`,
        entityType: 'task',
        entityId: task.id,
      },
    );
    await agentTriggers.onTaskOverdue(task, graceHours); // the AI farm agent; never throws
    escalated.push(task.id);
  }
  return { checked: candidates.length, escalated: escalated.length, ids: escalated };
}

/** How far ahead the next instance of a recurring task is scheduled. */
const RECURRENCE_DAYS = { daily: 1, weekly: 7, monthly: 30 };

/**
 * FR5.6: spawn the next instance of a recurring task once the current one closes.
 *
 * Idempotent through `recurrence_parent`: a task that already has a successor is
 * excluded by the query, so the chain advances by exactly one per cycle however
 * often this runs.
 */
async function spawnRecurringTasks({ now = new Date() } = {}) {
  const finished = await repo.findDueForRecurrence();
  const created = [];

  for (const task of finished) {
    const days = RECURRENCE_DAYS[task.recurrence];
    if (!days) continue;

    // Count forward from the original deadline where there was one, so a late
    // approval does not drag the whole schedule with it.
    const base = task.due_at ? new Date(task.due_at) : now;
    const nextDue = new Date(base.getTime() + days * 24 * 60 * 60 * 1000);

    const next = await repo.create({
      parcelId: task.parcel_id,
      createdBy: task.created_by,
      assignedTo: task.assigned_to,
      title: task.title,
      instructions: task.instructions,
      successCriteria: task.success_criteria,
      priority: task.priority,
      dueAt: nextDue,
      source: task.source,
      recurrence: task.recurrence,
      recurrenceParent: task.id,
    });

    if (next.assigned_to) {
      await notifications.notify(next.assigned_to, 'task_assigned', {
        title: `Recurring task: ${next.title}`,
        body: `Due ${nextDue.toDateString()}`,
        entityType: 'task',
        entityId: next.id,
      });
    }
    created.push(next.id);
  }
  return { finished: finished.length, created: created.length, ids: created };
}

module.exports = { escalateOverdueTasks, spawnRecurringTasks, RECURRENCE_DAYS };
