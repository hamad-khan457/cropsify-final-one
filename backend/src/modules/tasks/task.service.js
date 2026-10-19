const repo = require('./task.repository');
const { query } = require('../../config/database');
const { assertParcelAccess, resolveAccess } = require('../parcels/parcel.access');
const notifications = require('../notifications/notification.service');
const attachmentRepo = require('../attachments/attachment.repository');

/**
 * The task lifecycle, as data.
 *
 * Written out rather than scattered through if-statements because it is the rule
 * the whole accountability story rests on: work cannot be marked approved without
 * having been submitted with proof, and a rejection cannot be skipped past.
 *
 *   pending ⇄ in_progress ⇄ done      the manager moving their own work along
 *   in_progress|done → pending_review  submit, and only with photo proof attached
 *   pending_review → approved          the landowner accepts
 *   pending_review → needs_redo        the landowner rejects, with a reason
 *   needs_redo → in_progress           back round again
 *   anything live → cancelled          the landowner calls it off
 */
const TRANSITIONS = {
  pending:        ['in_progress', 'cancelled'],
  in_progress:    ['pending', 'done', 'pending_review', 'cancelled'],
  done:           ['in_progress', 'pending_review', 'cancelled'],
  pending_review: ['approved', 'needs_redo'],
  needs_redo:     ['in_progress', 'cancelled'],
  approved:       [],
  cancelled:      [],
};

/** Statuses a manager may set directly. Approval and rejection are not theirs. */
const MANAGER_SETTABLE = ['pending', 'in_progress', 'done'];

/** Hours past due before a task is escalated to the landowner (FR5.5, ER15). */
const ESCALATION_GRACE_HOURS = 24;

const TERMINAL = ['approved', 'cancelled'];

function notFound(what = 'Task') {
  return Object.assign(new Error(`${what} not found`), { statusCode: 404 });
}

function invalid(message, field) {
  const err = new Error(message);
  err.statusCode = 422;
  if (field) err.errors = [{ field, message }];
  return err;
}

function forbidden(message) {
  return Object.assign(new Error(message), { statusCode: 403 });
}

/** The task, plus the caller's access to its parcel. 404 if either is missing. */
async function loadWithAccess(userId, taskId, capability = 'read') {
  const task = await repo.findById(taskId);
  if (!task) throw notFound();
  const access = await assertParcelAccess(userId, task.parcel_id, capability);
  return { task, access };
}

/**
 * Walk the blocker chain. A cycle would otherwise loop forever the first time
 * something asked whether a task was ready to start.
 */
async function assertNoDependencyCycle(taskId, blockedBy) {
  if (!blockedBy) return;
  if (blockedBy === taskId) throw invalid('A task cannot block itself', 'blockedBy');

  const seen = new Set([taskId]);
  let current = blockedBy;
  while (current) {
    if (seen.has(current)) {
      throw invalid('That would create a circular dependency between tasks', 'blockedBy');
    }
    seen.add(current);
    const next = await repo.findById(current);
    if (!next) throw invalid('The blocking task does not exist', 'blockedBy');
    current = next.blocked_by;
  }
}

/** FR5.3: a blocked task stays put until its prerequisite is approved. */
async function assertNotBlocked(task) {
  if (!task.blocked_by) return;
  const blocker = await repo.findById(task.blocked_by);
  if (blocker && blocker.status !== 'approved') {
    throw invalid(
      `This task is waiting on "${blocker.title}", which is not approved yet`,
      'status',
    );
  }
}

// ---------------------------------------------------------------------------
// Create and read
// ---------------------------------------------------------------------------

async function createTask(userId, body) {
  const access = await assertParcelAccess(userId, body.parcelId, 'read');

  // The landowner can always create. A manager needs the flag their landowner set.
  if (!access.isOwner) {
    if (!access.can('write') || !access.canCreateTasks) {
      throw forbidden('You do not have permission to create tasks on this parcel');
    }
  }

  // Assigning to someone with no access to the parcel would leave a task nobody
  // can open — reject it rather than create the orphan.
  if (body.assignedTo) {
    const assigneeAccess = await resolveAccess(body.assignedTo, body.parcelId);
    if (!assigneeAccess) {
      throw invalid('That person is not assigned to this parcel', 'assignedTo');
    }
  }

  if (body.blockedBy) {
    const blocker = await repo.findById(body.blockedBy);
    if (!blocker || blocker.parcel_id !== body.parcelId) {
      throw invalid('The blocking task must be on the same parcel', 'blockedBy');
    }
  }

  const task = await repo.create({
    parcelId: body.parcelId,
    createdBy: userId,
    assignedTo: body.assignedTo,
    title: body.title,
    instructions: body.instructions,
    successCriteria: body.successCriteria,
    priority: body.priority,
    dueAt: body.dueAt,
    source: access.isOwner ? 'landowner' : 'manager',
    blockedBy: body.blockedBy,
    recurrence: body.recurrence,
  });

  if (task.assigned_to && task.assigned_to !== userId) {
    await notifications.notify(task.assigned_to, 'task_assigned', {
      title: `New task: ${task.title}`,
      body: task.due_at ? `Due ${new Date(task.due_at).toDateString()}` : null,
      entityType: 'task',
      entityId: task.id,
    });
  }
  return task;
}

/**
 * Create a task from an agent (satellite, weather, calendar, disease).
 *
 * No user is signed in, so there is no access check to make — the caller is the
 * system. It is exported for those modules rather than reachable over HTTP.
 */
async function createAgentTask({ parcelId, title, instructions, priority = 'high',
                                 source, dueAt, assignedTo }) {
  const { managersOfParcel } = require('../parcels/parcel.access');
  const assignee = assignedTo || (await managersOfParcel(parcelId))[0] || null;

  const task = await repo.create({
    parcelId, createdBy: null, assignedTo: assignee, title, instructions,
    priority, dueAt, source,
  });

  const { rows } = await query('SELECT owner_id FROM parcels WHERE id = $1', [parcelId]);
  await notifications.notifyMany(
    [assignee, rows[0]?.owner_id], 'task_assigned',
    { title: `Automatic task: ${title}`, body: instructions, entityType: 'task', entityId: task.id },
  );
  return task;
}

/**
 * Move a system-made task's due date because the plan behind it moved (a weather
 * reschedule). A finished task is left alone; the move is logged on the task.
 */
async function moveAgentTaskDue(taskId, dueAt, note) {
  const task = await repo.findById(taskId);
  if (!task || TERMINAL.includes(task.status) || task.status === 'done') return null;
  const updated = await repo.updateFields(taskId, { dueAt });
  await repo.addEvent(taskId, { action: 'rescheduled', fromStatus: task.status,
                                toStatus: task.status, note });
  return updated;
}

async function listTasks(userId, filters) {
  const { accessibleParcelIds } = require('../parcels/parcel.access');
  let parcelIds = await accessibleParcelIds(userId);

  if (filters.parcelId) {
    // Narrowing to a parcel the caller cannot reach is "not found", not an empty list.
    await assertParcelAccess(userId, filters.parcelId, 'read');
    parcelIds = [filters.parcelId];
  }
  return repo.findForParcels(parcelIds, filters);
}

async function getTask(userId, taskId) {
  const task = await repo.findById(taskId);
  if (!task) throw notFound();
  await assertParcelAccess(userId, task.parcel_id, 'read');
  return repo.findByIdDetailed(taskId);
}

async function updateTask(userId, taskId, body) {
  const { task, access } = await loadWithAccess(userId, taskId, 'write');
  if (TERMINAL.includes(task.status)) {
    throw invalid(`A ${task.status} task can no longer be edited`);
  }
  // Reassigning is the landowner's call: a manager handing work to someone else
  // would move responsibility without the owner knowing.
  if (body.assignedTo && body.assignedTo !== task.assigned_to && !access.isOwner) {
    throw forbidden('Only the landowner can reassign a task');
  }
  if (body.assignedTo) {
    const assigneeAccess = await resolveAccess(body.assignedTo, task.parcel_id);
    if (!assigneeAccess) throw invalid('That person is not assigned to this parcel', 'assignedTo');
  }

  const updated = await repo.updateFields(taskId, body);
  await repo.addEvent(taskId, { actorId: userId, action: 'edited', fromStatus: task.status,
                                toStatus: updated.status });

  if (body.assignedTo && body.assignedTo !== task.assigned_to) {
    await notifications.notify(body.assignedTo, 'task_assigned', {
      title: `Task reassigned to you: ${updated.title}`,
      entityType: 'task', entityId: taskId,
    });
  } else if (task.assigned_to && task.assigned_to !== userId) {
    // The instructions someone is working to changed under them: say so.
    await notifications.notify(task.assigned_to, 'task_updated', {
      title: `Task updated: ${updated.title}`,
      body: 'The landowner changed this task. Check the instructions before you continue.',
      entityType: 'task', entityId: taskId,
    });
  }
  return updated;
}

// ---------------------------------------------------------------------------
// The state machine
// ---------------------------------------------------------------------------

async function changeStatus(userId, taskId, nextStatus, { note } = {}) {
  const { task, access } = await loadWithAccess(userId, taskId, 'write');

  if (!TRANSITIONS[task.status].includes(nextStatus)) {
    throw invalid(
      `A task that is ${task.status.replace('_', ' ')} cannot become ${nextStatus.replace('_', ' ')}`,
      'status',
    );
  }
  if (!access.isOwner && !MANAGER_SETTABLE.includes(nextStatus)) {
    throw forbidden('Only the landowner can approve, reject or cancel a task');
  }
  if (nextStatus === 'in_progress') await assertNotBlocked(task);

  const updated = await repo.applyStatus(task.id, task.status, nextStatus, {
    actorId: userId, action: 'status_changed', note,
  });
  // Lost a race with a concurrent change.
  if (!updated) throw invalid('That task has already moved on. Reload and try again.');
  if (nextStatus === 'cancelled' && task.assigned_to && task.assigned_to !== userId) {
    await notifications.notify(task.assigned_to, 'task_cancelled', {
      title: `Task cancelled: ${task.title}`, body: note || null,
      entityType: 'task', entityId: taskId,
    });
  }
  return updated;
}

/**
 * Submit for approval (FR5.17, ER16).
 *
 * Proof is required, not encouraged. A task that can be marked complete with a
 * sentence is exactly the unverified verbal reporting the product exists to
 * replace, so this is the one place the rule is enforced.
 */
async function submitForReview(userId, taskId, { note } = {}) {
  const loaded = await loadWithAccess(userId, taskId, 'write');
  const { access } = loaded;
  let { task } = loaded;

  if (!access.isOwner && task.assigned_to !== userId) {
    throw forbidden('Only the assigned manager can submit this task');
  }
  // The app has no separate "start" step: work done on a task that was never
  // started (pending) or was sent back (needs_redo) starts it now, in the log,
  // rather than refusing a manager who has photographed the finished work.
  if (task.status === 'pending' || task.status === 'needs_redo') {
    if (await repo.countProof(taskId) === 0) {
      throw invalid('Attach a photo of the completed work before submitting', 'attachments');
    }
    await assertNotBlocked(task);
    const started = await repo.applyStatus(task.id, task.status, 'in_progress', {
      actorId: userId, action: 'status_changed', note: 'Started on submission',
    });
    if (!started) throw invalid('That task has already moved on. Reload and try again.');
    task = started;
  }

  if (!TRANSITIONS[task.status].includes('pending_review')) {
    throw invalid(`A task that is ${task.status.replace('_', ' ')} cannot be submitted for review`,
                  'status');
  }
  if (await repo.countProof(taskId) === 0) {
    throw invalid('Attach a photo of the completed work before submitting', 'attachments');
  }

  const updated = await repo.applyStatus(task.id, task.status, 'pending_review', {
    actorId: userId, action: 'submitted', note, stamps: { submitted_at: 'NOW' },
  });
  if (!updated) throw invalid('That task has already moved on. Reload and try again.');

  const { rows } = await query('SELECT owner_id FROM parcels WHERE id = $1', [task.parcel_id]);
  await notifications.notify(rows[0].owner_id, 'task_submitted', {
    title: `Ready for review: ${task.title}`,
    body: note || 'Photo proof attached',
    entityType: 'task', entityId: taskId,
  });
  return updated;
}

async function approve(userId, taskId, { note } = {}) {
  const { task } = await loadWithAccess(userId, taskId, 'owner');
  if (task.status !== 'pending_review') {
    throw invalid('Only a task awaiting review can be approved', 'status');
  }

  const updated = await repo.applyStatus(task.id, 'pending_review', 'approved', {
    actorId: userId, action: 'approved', note, stamps: { approved_at: 'NOW' },
  });
  if (!updated) throw invalid('That task has already moved on. Reload and try again.');

  if (task.assigned_to) {
    await notifications.notify(task.assigned_to, 'task_approved', {
      title: `Approved: ${task.title}`, body: note || null,
      entityType: 'task', entityId: taskId,
    });
  }
  return updated;
}

/** FR5.9, ER18 — rejection without a reason is not rejection, it is a dead end. */
async function reject(userId, taskId, { reason }) {
  const { task } = await loadWithAccess(userId, taskId, 'owner');
  if (task.status !== 'pending_review') {
    throw invalid('Only a task awaiting review can be rejected', 'status');
  }
  if (!reason || !reason.trim()) {
    throw invalid('Tell the manager what needs redoing', 'reason');
  }

  const updated = await repo.applyStatus(task.id, 'pending_review', 'needs_redo', {
    actorId: userId, action: 'rejected', note: reason.trim(),
    stamps: { submitted_at: 'NULL' },
  });
  if (!updated) throw invalid('That task has already moved on. Reload and try again.');

  if (task.assigned_to) {
    await notifications.notify(task.assigned_to, 'task_rejected', {
      title: `Needs redoing: ${task.title}`, body: reason.trim(),
      entityType: 'task', entityId: taskId,
    });
  }
  return updated;
}

// ---------------------------------------------------------------------------
// Subtasks and proof
// ---------------------------------------------------------------------------

async function addSubtask(userId, taskId, body) {
  const { task } = await loadWithAccess(userId, taskId, 'write');
  if (TERMINAL.includes(task.status)) {
    throw invalid(`A ${task.status} task can no longer be changed`);
  }
  await assertWorkerOnParcel(body.assignedWorkerId, task.parcel_id);
  const subtask = await repo.addSubtask(taskId, body);

  if (subtask.assigned_worker_id) await notifyWorkerOfJob(subtask);
  return subtask;
}

/**
 * A subtask goes to a worker of the task's own parcel, by their login. Anyone
 * else - another parcel's worker, a manager, a stranger's id - would be handed
 * work on land they have nothing to do with.
 */
async function assertWorkerOnParcel(workerUserId, parcelId) {
  if (!workerUserId) return;
  if (!await require('../workers/worker.service').isWorkerOnParcel(workerUserId, parcelId)) {
    throw invalid('That worker is not working on this parcel', 'assignedWorkerId');
  }
}

function notifyWorkerOfJob(subtask) {
  return notifications.notify(subtask.assigned_worker_id, 'task_assigned', {
    title: `New job: ${subtask.title}`, entityType: 'task', entityId: subtask.task_id,
  });
}

async function updateSubtask(userId, subtaskId, body) {
  const subtask = await repo.findSubtaskById(subtaskId);
  if (!subtask) throw notFound('Subtask');

  const access = await resolveAccess(userId, subtask.parcel_id);
  // A worker has no parcel access at all, but may tick off their own subtask —
  // the one case where someone acts on a parcel without being attached to it.
  const isAssignedWorker = subtask.assigned_worker_id === userId;
  if (!access && !isAssignedWorker) throw notFound('Subtask');
  if (access && !access.can('write') && !isAssignedWorker) {
    throw forbidden('You do not have permission to change this subtask');
  }
  // A worker may only report their own progress, never rewrite the instruction.
  if (!access && isAssignedWorker && (body.title || body.details || body.assignedWorkerId)) {
    throw forbidden('You can only mark this job done or not done');
  }
  await assertWorkerOnParcel(body.assignedWorkerId, subtask.parcel_id);

  const updated = await repo.updateSubtask(subtaskId, body);
  if (body.assignedWorkerId && body.assignedWorkerId !== subtask.assigned_worker_id) {
    await repo.addEvent(subtask.task_id, {
      actorId: userId, action: 'subtask_assigned', note: updated.title,
    });
    await notifyWorkerOfJob(updated);
  }
  if (body.isDone !== undefined) {
    await repo.addEvent(subtask.task_id, {
      actorId: userId,
      action: body.isDone ? 'subtask_completed' : 'subtask_reopened',
      note: updated.title,
    });
  }
  return updated;
}

/** A worker's own jobs (FR1.25). Scoped by assignment, so it needs no parcel access. */
async function mySubtasks(userId) {
  return repo.findSubtasksForWorker(userId);
}

async function removeSubtask(userId, subtaskId) {
  const subtask = await repo.findSubtaskById(subtaskId);
  if (!subtask) throw notFound('Subtask');
  await assertParcelAccess(userId, subtask.parcel_id, 'write');
  await repo.deleteSubtask(subtaskId);
  await repo.addEvent(subtask.task_id, {
    actorId: userId, action: 'subtask_removed', note: subtask.title,
  });
}

/**
 * Attach an already-uploaded file as proof.
 *
 * Upload and attach are separate steps so a flaky connection cannot lose both.
 * Only the uploader may attach their own file, which keeps the attachments
 * module's ownership rule intact rather than working around it.
 */
async function attachProof(userId, taskId, attachmentId) {
  const { task } = await loadWithAccess(userId, taskId, 'write');
  if (TERMINAL.includes(task.status)) {
    throw invalid(`A ${task.status} task can no longer be changed`);
  }

  const attachment = await attachmentRepo.findById(attachmentId);
  if (!attachment || attachment.uploaded_by !== userId) throw notFound('Attachment');
  if (attachment.kind !== 'task_proof') {
    throw invalid('That file was not uploaded as task proof', 'attachmentId');
  }

  await repo.attachProof(taskId, attachmentId, userId);
  await repo.addEvent(taskId, { actorId: userId, action: 'proof_added' });
  return repo.findByIdDetailed(taskId);
}

/**
 * Take a proof photo off a task - a blurred shot replaced by a better one.
 *
 * Only while the work is still with the manager: once submitted, the photos are
 * what the landowner is judging, and after approval they are the record. Only
 * the person who took it may remove it, and the file goes with it.
 */
async function removeProof(userId, taskId, attachmentId) {
  const { task } = await loadWithAccess(userId, taskId, 'write');
  if (['pending_review', ...TERMINAL].includes(task.status)) {
    throw invalid(task.status === 'pending_review'
      ? 'This task is with the landowner for review; its photos cannot change now'
      : `A ${task.status} task can no longer be changed`);
  }
  const attachment = await attachmentRepo.findById(attachmentId);
  if (!attachment || attachment.uploaded_by !== userId) throw notFound('Photo');

  if (!await repo.detachProof(taskId, attachmentId)) throw notFound('Photo');
  await repo.addEvent(taskId, { actorId: userId, action: 'proof_removed' });
  // The file is only this task's proof; a stray file left behind is harmless, a
  // failure here must not undo the removal the manager asked for.
  try {
    await require('../attachments/attachment.service').remove(attachmentId, userId);
  } catch (err) {
    console.error('[tasks] removed proof file not deleted:', err.message);
  }
  return repo.findByIdDetailed(taskId);
}

/**
 * Delete a task the landowner created, before anyone has worked on it.
 *
 * Once there is a photo, a ticked subtask or a submission, the task is evidence
 * of work and is cancelled instead (status `cancelled`, history kept). Tasks the
 * system raised - satellite, weather, crop calendar - back a Risk Log entry or a
 * plan activity, so they are cancelled too, never deleted.
 */
async function deleteTask(userId, taskId) {
  const { task } = await loadWithAccess(userId, taskId, 'owner');
  if (task.source !== 'landowner') {
    throw invalid('This task was raised by the system; cancel it instead', 'status');
  }
  if (TERMINAL.includes(task.status) || task.status === 'pending_review'
      || await repo.hasRecordedWork(taskId)) {
    throw Object.assign(
      invalid('Work has already been recorded on this task, so it cannot be deleted. Cancel it instead.',
              'status'),
      { statusCode: 409 },
    );
  }
  await repo.deleteTask(taskId);
  if (task.assigned_to) {
    await notifications.notify(task.assigned_to, 'task_cancelled', {
      title: `Task removed: ${task.title}`,
      body: 'The landowner deleted this task before work started.',
      entityType: 'parcel', entityId: task.parcel_id,
    });
  }
  return { id: taskId };
}

/**
 * Who may see a proof photo: anyone who can read a task it is attached to - the
 * landowner reviewing it as much as the manager who took it.
 */
async function canSeeProof(userId, attachmentId) {
  for (const parcelId of await repo.parcelsForProof(attachmentId)) {
    if (await resolveAccess(userId, parcelId)) return true;
  }
  return false;
}

// ---------------------------------------------------------------------------
// Reports and templates
// ---------------------------------------------------------------------------

async function report(userId, filters) {
  const { accessibleParcelIds } = require('../parcels/parcel.access');
  let parcelIds = await accessibleParcelIds(userId);
  if (filters.parcelId) {
    await assertParcelAccess(userId, filters.parcelId, 'read');
    parcelIds = [filters.parcelId];
  }
  const stats = await repo.report(parcelIds, filters);
  if (!stats) return { total: 0 };

  return {
    ...stats,
    completionRate: stats.total ? Math.round((stats.approved / stats.total) * 100) : null,
    avgHoursToApprove: stats.avg_hours_to_approve === null
      ? null : Number(stats.avg_hours_to_approve),
  };
}

const createTemplate = (userId, body) => repo.createTemplate(userId, body);
const listTemplates = (userId) => repo.listTemplates(userId);

async function deleteTemplate(userId, id) {
  if (!await repo.deleteTemplate(id, userId)) throw notFound('Template');
}

module.exports = {
  createTask, createAgentTask, moveAgentTaskDue, listTasks, getTask, updateTask,
  changeStatus, submitForReview, approve, reject,
  addSubtask, updateSubtask, removeSubtask, mySubtasks, attachProof, removeProof, deleteTask,
  canSeeProof,
  report, createTemplate, listTemplates, deleteTemplate,
  assertNoDependencyCycle,
  TRANSITIONS, MANAGER_SETTABLE, ESCALATION_GRACE_HOURS,
};
