/**
 * What becomes of the AI farm agent's write calls (docs/AGENT-PLAN.md section 4).
 *
 *   propose(ctx, action)   the policy decides; then, in live mode, an allowed
 *                          change is carried out, one needing approval is stored
 *                          and pushed to the landowner, a refused one recorded.
 *                          In shadow mode the verdict is recorded and nothing
 *                          happens. Returns what the model is told.
 *   approve(userId, id)    the landowner carries a pending action out (only the
 *                          parcel's owner, before it expires, while the task is
 *                          as it was when proposed)
 *   reject(userId, id)     the landowner turns it down
 *
 * Changes go through the tasks and notifications services, with their own rules
 * and history; this file never writes a task row itself.
 */
const repo = require('./agents.repository');
const policy = require('./agents.policy');
const taskService = require('../tasks/task.service');
const notifications = require('../notifications/notification.service');
const { assertParcelAccess, accessibleParcelIds } = require('../parcels/parcel.access');

const APPROVAL_HOURS = 24;
// A task the agent creates is due at 09:00 in Pakistan (04:00 UTC), like the calendar's.
const dueAt = (date) => new Date(`${date}T04:00:00.000Z`);
// The end of a Pakistan day, in UTC: 23:59 PKT.
const endOfDay = (date) => new Date(`${date}T18:59:00.000Z`);

function httpError(statusCode, message, code, field = 'id') {
  return Object.assign(new Error(message), { statusCode, details: { code }, errors: [{ field, message }] });
}

/** Urdu for someone who chose Urdu; English for someone who chose English; else by role, as announcements do. */
function pick(person, en, ur) {
  const urdu = (person?.lang || (person?.role === 'worker' ? 'ur' : 'en')) === 'ur';
  return (urdu && ur) ? ur : (en || ur);
}

const AGENT_TITLE = { en: 'Farm agent', ur: 'فارم ایجنٹ' };

async function tell(userId, { en, ur, entityType = 'parcel', entityId, type = 'agent_action', title }) {
  if (!userId) return;
  const person = await repo.langOf(userId);
  const urdu = pick(person, 'en', 'ur') === 'ur';
  await notifications.notify(userId, type, {
    title: title ? (urdu ? title.ur : title.en) : (urdu ? AGENT_TITLE.ur : AGENT_TITLE.en),
    body: pick(person, en, ur), entityType, entityId,
  });
}

/** One line saying what the action is, for the inbox and the approval push (English, like task titles). */
function describe(kind, payload, taskTitle) {
  const t = taskTitle ? `"${taskTitle}"` : 'a task';
  switch (kind) {
    case 'create_task': return `New ${payload.category} task: ${payload.title}${payload.due_date ? ` (due ${payload.due_date})` : ''}`;
    case 'cancel_task': return `Cancel ${t}`;
    case 'notify': return `Message to the ${payload.to}`;
    case 'update_task': {
      const parts = [];
      if (payload.due_date) parts.push(`move to ${payload.due_date}`);
      if (payload.priority) parts.push(`priority ${payload.priority}`);
      if (payload.reassign_to) parts.push('reassign');
      if (payload.add_note) parts.push('add a note');
      return `Update ${t}: ${parts.join(', ')}`;
    }
    default: return kind;
  }
}

/** The task's instructions as the manager reads them: their language first, then the steps and why. */
async function taskInstructions(managerId, action) {
  const person = managerId ? await repo.langOf(managerId) : null;
  return [pick(person, action.textEn, action.textUr), action.instructions, `Why: ${action.reason}`]
    .filter(Boolean).join('\n\n');
}

// ---------------------------------------------------------------------------
// Proposing
// ---------------------------------------------------------------------------

async function policyFacts(ctx) {
  const tools = require('./agents.tools');
  const [tasks, recent, sentToday, budget] = await Promise.all([
    repo.agentTasks(ctx.parcel.id),
    repo.recentAgentActions(ctx.parcel.id, policy.DUPLICATE_DAYS),
    repo.agentNotificationsToday(ctx.parcel.id),
    ctx.cache.has('get_budget') ? ctx.cache.get('get_budget') : tools.getBudget(ctx).catch(() => null),
  ]);
  return {
    today: ctx.today,
    actionsSoFar: ctx.actionsSoFar,
    maxActions: ctx.maxActions,
    notificationsToday: sentToday,
    maxNotifications: ctx.maxNotifications,
    overBudget: Boolean(budget?.over_budget),
    hasManager: ctx.managers.length > 0,
    openTasks: tasks.filter((t) => !policy.TERMINAL.has(t.status))
      .map((t) => ({ ref: ctx.refs.ref('task', t.id), title: t.title, instructions: t.instructions, source: t.source })),
    recentActions: recent,
  };
}

/** What is stored: references the model used and the ids they stand for. */
function payloadOf(action) {
  return {
    category: action.category ?? null,
    title: action.title ?? null,
    instructions: action.instructions ?? null,
    due_date: action.dueDate ?? null,
    priority: action.priority ?? null,
    add_note: action.note ?? null,
    reassign_to: action.reassignTo ?? null,
    to: action.to ?? null,
    task_ref: action.task?.ref ?? null,
    task_title: action.task?.title ?? null,
    from_due_date: action.task?.due ?? null,
    from_priority: action.task?.priority ?? null,
  };
}

function expiryOf(action, now) {
  let expires = new Date(now.getTime() + APPROVAL_HOURS * 3600 * 1000);
  const date = action.kind === 'create_task' ? action.dueDate : action.task?.due;
  if (date) expires = new Date(Math.min(expires.getTime(), endOfDay(date).getTime()));
  return expires;
}

/** Carry out an allowed change now (live mode), as the system. */
async function carryOut(ctx, action) {
  const taskId = action.task?.id;
  const note = `AI agent: ${action.reason}`;
  switch (action.kind) {
    case 'create_task': {
      const task = await taskService.createAgentTask({
        parcelId: ctx.parcel.id, title: action.title, priority: 'medium', source: 'ai_agent',
        dueAt: dueAt(action.dueDate), instructions: await taskInstructions(ctx.managers[0], action),
      });
      return { taskId: task.id };
    }
    case 'update_task': {
      if (action.dueDate) await taskService.moveAgentTaskDue(taskId, dueAt(action.dueDate), note);
      if (action.priority) await taskService.setAgentTaskPriority(taskId, action.priority, note);
      if (action.note) await taskService.addAgentNote(taskId, { action: 'agent_note', note: action.note });
      await tellAssignee(action.task, action);
      return { taskId };
    }
    case 'notify': {
      const to = action.to === 'manager' ? ctx.managers[0] : ctx.parcel.owner_id;
      await tell(to, { en: action.textEn, ur: action.textUr, entityId: ctx.parcel.id });
      return {};
    }
    default:
      throw new Error(`${action.kind} is never carried out without approval`);
  }
}

async function tellAssignee(task, action) {
  if (!task?.assigned_to) return;
  const what = describe(action.kind, payloadOf(action), task.title);
  await tell(task.assigned_to, {
    en: action.textEn || `${what}. ${action.reason}`,
    ur: action.textUr || null,
    entityType: 'task', entityId: task.id,
  });
}

/**
 * The policy's verdict, carried out according to the mode. Never throws for a
 * refused or failed action: the model is told, and the run goes on.
 */
async function propose(ctx, action) {
  const decision = policy.decide(action, await policyFacts(ctx));
  const payload = payloadOf(action);
  const base = {
    runId: ctx.run.id, parcelId: ctx.parcel.id, kind: action.kind, category: action.category,
    taskId: action.task?.id ?? null, payload, reason: action.reason, textEn: action.textEn, textUr: action.textUr,
    verdict: decision.verdict, why: decision.why, taskUpdatedAt: action.task?.updated_at ?? null,
  };

  if (decision.verdict === 'refused') {
    await repo.insertAction({ ...base, status: 'refused' });
    return { status: 'refused', why: decision.why, ...(decision.hint ? { hint: decision.hint } : {}) };
  }
  ctx.actionsSoFar += 1;
  if (!ctx.live) {
    await repo.insertAction({ ...base, status: 'shadow' });
    return { status: 'shadow', why: `recorded only (shadow mode); the policy says: ${decision.why}`,
             would_be: decision.verdict === 'auto' ? 'done' : 'awaiting_approval' };
  }

  if (decision.verdict === 'approval') {
    const stored = await repo.insertAction({ ...base, status: 'awaiting_approval', expiresAt: expiryOf(action, ctx.now) });
    const what = describe(action.kind, payload, action.task?.title);
    await tell(ctx.parcel.owner_id, {
      type: 'agent_approval', title: { en: 'The farm agent asks for your approval', ur: 'فارم ایجنٹ آپ کی منظوری چاہتا ہے' },
      en: `${what}. ${action.reason}`, ur: `${what}. ${action.reason}`, entityId: ctx.parcel.id,
    });
    return { status: 'awaiting_approval', why: decision.why, approval_expires: stored.expires_at };
  }

  try {
    const { taskId } = await carryOut(ctx, action);
    await repo.insertAction({ ...base, taskId: taskId ?? base.taskId, status: 'done' });
    const result = { status: 'done', why: decision.why };
    if (action.kind === 'create_task' && taskId) result.task = ctx.refs.ref('task', taskId);
    return result;
  } catch (err) {
    console.error('[ai-agent] could not carry out', action.kind, err.message);
    await repo.insertAction({ ...base, status: 'failed', error: String(err.message).slice(0, 300) });
    return { status: 'refused', why: `it could not be done: ${err.message}` };
  }
}

// ---------------------------------------------------------------------------
// The landowner's decision
// ---------------------------------------------------------------------------

const inFlight = new Set();

async function loadPending(userId, actionId) {
  const action = await repo.findAction(actionId);
  if (!action) throw httpError(404, 'Agent action not found', 'NOT_FOUND');
  // Only the landowner decides; anyone else is told it does not exist.
  await assertParcelAccess(userId, action.parcel_id, 'owner');
  if (action.status !== 'awaiting_approval') {
    throw httpError(409, `This action was already ${action.status.replace('_', ' ')}`, 'ACTION_DECIDED');
  }
  if (action.expires_at && new Date(action.expires_at) <= new Date()) {
    await repo.decideAction(actionId, { status: 'expired' });
    throw httpError(409, 'This proposal expired before it was approved', 'ACTION_EXPIRED');
  }
  return action;
}

async function approve(userId, actionId) {
  if (inFlight.has(actionId)) throw httpError(409, 'This action is being decided', 'ACTION_DECIDED');
  inFlight.add(actionId);
  try {
    const action = await loadPending(userId, actionId);
    const p = action.payload;
    let task = null;
    if (action.task_id) {
      task = await repo.agentTask(action.parcel_id, action.task_id);
      const changed = !task || (action.task_updated_at
        && new Date(task.updated_at).getTime() !== new Date(action.task_updated_at).getTime());
      if (changed) {
        await repo.decideAction(actionId, { status: 'failed', decidedBy: userId,
                                            error: 'the task changed after the proposal' });
        throw httpError(409, 'The task changed after the agent proposed this. Nothing was done.', 'ACTION_STALE');
      }
    }

    const note = `AI agent (approved by the landowner): ${action.reason}`;
    let taskId = null;
    switch (action.kind) {
      case 'create_task': {
        const managers = await require('../parcels/parcel.access').managersOfParcel(action.parcel_id);
        const created = await taskService.createAgentTask({
          parcelId: action.parcel_id, title: p.title, priority: 'medium', source: 'ai_agent',
          dueAt: p.due_date ? dueAt(p.due_date) : null,
          instructions: await taskInstructions(managers[0], {
            textEn: action.text_en, textUr: action.text_ur, instructions: p.instructions, reason: action.reason }),
        });
        taskId = created.id;
        break;
      }
      case 'update_task':
        if (p.reassign_to) await taskService.updateTask(userId, action.task_id, { assignedTo: p.reassign_to });
        if (p.due_date) await taskService.moveAgentTaskDue(action.task_id, dueAt(p.due_date), note);
        if (p.priority) await taskService.setAgentTaskPriority(action.task_id, p.priority, note);
        if (p.add_note) await taskService.addAgentNote(action.task_id, { action: 'agent_note', note: p.add_note });
        break;
      case 'cancel_task':
        await taskService.changeStatus(userId, action.task_id, 'cancelled', { note });
        break;
      default:
        throw httpError(409, `A ${action.kind} needs no approval`, 'ACTION_DECIDED');
    }

    const decided = await repo.decideAction(actionId, { status: 'approved', decidedBy: userId, taskId });
    if (!decided) throw httpError(409, 'This action was already decided', 'ACTION_DECIDED');
    if (action.kind !== 'create_task' && task?.assigned_to && (action.text_en || action.text_ur)) {
      await tell(task.assigned_to, { en: action.text_en, ur: action.text_ur, entityType: 'task', entityId: task.id });
    }
    return present(decided, { ...action, ...decided });
  } finally {
    inFlight.delete(actionId);
  }
}

async function reject(userId, actionId, { note } = {}) {
  await loadPending(userId, actionId);
  const decided = await repo.decideAction(actionId, { status: 'rejected', decidedBy: userId, note: note || null });
  if (!decided) throw httpError(409, 'This action was already decided', 'ACTION_DECIDED');
  return present(decided, decided);
}

// ---------------------------------------------------------------------------
// The inbox
// ---------------------------------------------------------------------------

/** One action as the app shows it, in the reader's language where the agent wrote both. */
function present(a, extra = {}, reader = null) {
  const p = a.payload || {};
  const taskTitle = extra.task_title || p.task_title || null;
  const triggers = (extra.triggers || []).map((t) => t.type);
  return {
    id: a.id,
    parcelId: a.parcel_id,
    parcelName: extra.parcel_name ?? null,
    kind: a.kind,
    category: a.category,
    summary: describe(a.kind, p, taskTitle),
    reason: a.reason,
    message: reader ? pick(reader, a.text_en, a.text_ur) : (a.text_en || null),
    taskId: a.task_id,
    taskTitle,
    taskStatus: extra.task_status ?? null,
    dueDate: p.due_date || extra.task_due || null,
    verdict: a.verdict,
    why: a.why,
    status: a.status,
    mode: extra.mode ?? null,
    simulated: Boolean(extra.simulated),
    triggers,
    createdAt: a.created_at,
    expiresAt: a.expires_at,
    decidedAt: a.decided_at,
    canDecide: a.status === 'awaiting_approval' && Boolean(reader && extra.owner_id === reader.id),
  };
}

async function inbox(userId, { parcelId } = {}) {
  let parcelIds = await accessibleParcelIds(userId);
  if (parcelId) {
    await assertParcelAccess(userId, parcelId, 'read');
    parcelIds = [parcelId];
  }
  await repo.expireApprovals();
  const person = await repo.langOf(userId);
  const reader = { id: userId, lang: person?.lang, role: person?.role };
  const [pending, recent] = await Promise.all([
    repo.actionsForParcels(parcelIds, { pendingOnly: true }),
    repo.actionsForParcels(parcelIds, { pendingOnly: false }),
  ]);
  return {
    pending: pending.map((a) => present(a, a, reader)),
    recent: recent.filter((a) => a.status !== 'refused').map((a) => present(a, a, reader)),
  };
}

module.exports = { propose, approve, reject, inbox, describe, pick, APPROVAL_HOURS };
