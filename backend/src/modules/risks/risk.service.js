/**
 * The Risk Log (FR3.5).
 *
 * Agents call `record()`; nothing writes the table directly. Satellite (8.3) and
 * disease (8.4) will call the same function, which is why the payload is generic
 * and the dedupe key is composed by the caller.
 *
 * There is no delete, and none may be added. FR3.5 is explicit that the log is
 * persistent and cannot be removed by users — a log a landowner can prune is not
 * evidence of anything.
 */
const repo = require('./risk.repository');
const { assertParcelAccess, accessibleParcelIds, managersOfParcel } = require('../parcels/parcel.access');

function notFound() {
  return Object.assign(new Error('Risk not found'), { statusCode: 404 });
}

function invalid(message, field) {
  const err = new Error(message);
  err.statusCode = 422;
  if (field) err.errors = [{ field, message }];
  return err;
}

/**
 * File a risk.
 *
 * Never throws into the agent's path: a weather alert that was raised must not be
 * rolled back because logging it failed. Returns null when it was a duplicate or
 * when logging failed, and the caller carries on.
 *
 * @returns {Promise<object|null>} the new entry, or null if already logged
 */
async function record(risk) {
  try {
    return await repo.record(risk);
  } catch (err) {
    console.error('[risks] could not record', risk.dedupeKey || risk.riskType, err.message);
    return null;
  }
}

/**
 * File a risk and raise the work for it in one step (ER10, ER33).
 *
 * This is the shape the SRS's agentic claim takes: detect, decide, assign, log —
 * with no landowner in the loop. Satellite and disease will both use it.
 */
async function recordAndAssign(risk, { taskTitle, taskInstructions, priority = 'high',
                                       dueAt, scanId, taskSource } = {}) {
  const entry = await record(risk);
  if (!entry || !taskTitle) return entry;

  try {
    const taskService = require('../tasks/task.service');
    const managers = await managersOfParcel(risk.parcelId);
    const assignee = managers[0] || null;

    const task = await taskService.createAgentTask({
      parcelId: risk.parcelId,
      title: taskTitle,
      instructions: taskInstructions || risk.detail,
      priority,
      // tasks.source has no 'agent': an agent that files under its own name
      // says which kind of work it raises (the recovery check raises satellite work).
      source: taskSource || (risk.source === 'manual' ? 'landowner' : risk.source),
      dueAt,
      assignedTo: assignee,
      // A disease risk's task links to the scan, so finishing it asks what was applied.
      scanId,
    });

    return await repo.attachTask(entry.id, task.id, assignee);
  } catch (err) {
    // The risk is logged either way; a failure to raise work is worth knowing
    // about but must not lose the detection.
    console.error('[risks] logged but could not raise a task', entry.id, err.message);
    return entry;
  }
}

async function list(userId, filters) {
  let parcelIds = await accessibleParcelIds(userId);
  if (filters.parcelId) {
    await assertParcelAccess(userId, filters.parcelId, 'read');
    parcelIds = [filters.parcelId];
  }
  return repo.list(parcelIds, filters);
}

async function getOne(userId, id) {
  const risk = await repo.findById(id);
  if (!risk) throw notFound();
  await assertParcelAccess(userId, risk.parcel_id, 'read');
  return risk;
}

async function summary(userId, filters = {}) {
  let parcelIds = await accessibleParcelIds(userId);
  if (filters.parcelId) {
    await assertParcelAccess(userId, filters.parcelId, 'read');
    parcelIds = [filters.parcelId];
  }
  return repo.summary(parcelIds, filters);
}

/**
 * Close an entry. A note is required — "resolved" with no explanation tells the
 * next person nothing, and the log exists to be read later.
 */
async function resolve(userId, id, { status = 'resolved', note }) {
  const risk = await repo.findById(id);
  if (!risk) throw notFound();
  await assertParcelAccess(userId, risk.parcel_id, 'write');

  if (!note || !note.trim()) {
    throw invalid('Say what was done about it', 'note');
  }
  const updated = await repo.resolve(id, { status, userId, note: note.trim() });
  if (!updated) throw invalid('That risk has already been closed');
  return updated;
}

/**
 * Close an entry on the evidence of an agent, not a person (the satellite
 * recovery check). resolved_by stays NULL — nobody signed it off — and the note
 * says what was measured. Never throws into the agent's path.
 */
async function resolveBySystem(id, note) {
  try {
    return await repo.resolve(id, { status: 'resolved', userId: null, note });
  } catch (err) {
    console.error('[risks] could not close', id, err.message);
    return null;
  }
}

/** The open entry an agent already filed for this parcel and kind, if any. */
function findOpen(parcelId, source, riskType) {
  return repo.findOpen(parcelId, source, riskType);
}

module.exports = { record, recordAndAssign, list, getOne, summary, resolve, resolveBySystem, findOpen };
