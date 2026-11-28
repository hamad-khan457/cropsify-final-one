const service = require('./task.service');
const { success } = require('../../utils/response.utils');

async function create(req, res, next) {
  try {
    const task = await service.createTask(req.user.sub, req.body);
    return success(res, { task }, 'Task created', 201);
  } catch (err) { next(err); }
}

async function list(req, res, next) {
  try {
    const tasks = await service.listTasks(req.user.sub, {
      // Repeatable query param: ?status=pending&status=in_progress
      status: req.query.status
        ? (Array.isArray(req.query.status) ? req.query.status : [req.query.status])
        : null,
      assignedTo: req.query.assignedTo,
      parcelId: req.query.parcelId,
      overdue: req.query.overdue === 'true',
      limit: Math.min(parseInt(req.query.limit, 10) || 50, 100),
      offset: parseInt(req.query.offset, 10) || 0,
    });
    return success(res, { tasks }, 'Tasks fetched');
  } catch (err) { next(err); }
}

async function listComments(req, res, next) {
  try {
    return success(res, { comments: await service.listComments(req.user.sub, req.params.id) });
  } catch (err) { next(err); }
}

async function addComment(req, res, next) {
  try {
    const comment = await service.addComment(req.user.sub, req.params.id, req.body.body);
    return success(res, { comment }, 'Comment added', 201);
  } catch (err) { next(err); }
}

async function getOne(req, res, next) {
  try {
    return success(res, { task: await service.getTask(req.user.sub, req.params.id) });
  } catch (err) { next(err); }
}

async function update(req, res, next) {
  try {
    const task = await service.updateTask(req.user.sub, req.params.id, req.body);
    return success(res, { task }, 'Task updated');
  } catch (err) { next(err); }
}

async function changeStatus(req, res, next) {
  try {
    const task = await service.changeStatus(req.user.sub, req.params.id, req.body.status, {
      note: req.body.note,
    });
    return success(res, { task }, 'Task status updated');
  } catch (err) { next(err); }
}

async function submit(req, res, next) {
  try {
    const task = await service.submitForReview(req.user.sub, req.params.id, { note: req.body.note });
    return success(res, { task }, 'Task submitted for review');
  } catch (err) { next(err); }
}

async function approve(req, res, next) {
  try {
    const task = await service.approve(req.user.sub, req.params.id, { note: req.body.note });
    return success(res, { task }, 'Task approved');
  } catch (err) { next(err); }
}

async function reject(req, res, next) {
  try {
    const task = await service.reject(req.user.sub, req.params.id, { reason: req.body.reason });
    return success(res, { task }, 'Task sent back for redoing');
  } catch (err) { next(err); }
}

async function addSubtask(req, res, next) {
  try {
    const subtask = await service.addSubtask(req.user.sub, req.params.id, req.body);
    return success(res, { subtask }, 'Subtask added', 201);
  } catch (err) { next(err); }
}

async function updateSubtask(req, res, next) {
  try {
    const subtask = await service.updateSubtask(req.user.sub, req.params.id, req.body);
    return success(res, { subtask }, 'Subtask updated');
  } catch (err) { next(err); }
}

async function completeJobStep(req, res, next) {
  try {
    const subtask = await service.completeJobStep(req.user.sub, req.params.id, req.body.step);
    return success(res, { subtask }, 'Step done');
  } catch (err) { next(err); }
}

async function attachJobProof(req, res, next) {
  try {
    const subtask = await service.attachJobProof(req.user.sub, req.params.id, req.body.attachmentId);
    return success(res, { subtask }, 'Photo saved');
  } catch (err) { next(err); }
}

async function mySubtasks(req, res, next) {
  try {
    return success(res, { subtasks: await service.mySubtasks(req.user.sub) }, 'Subtasks fetched');
  } catch (err) { next(err); }
}

async function removeSubtask(req, res, next) {
  try {
    await service.removeSubtask(req.user.sub, req.params.id);
    return success(res, {}, 'Subtask removed');
  } catch (err) { next(err); }
}

async function attachProof(req, res, next) {
  try {
    const task = await service.attachProof(req.user.sub, req.params.id, req.body.attachmentId);
    return success(res, { task }, 'Proof attached', 201);
  } catch (err) { next(err); }
}

async function report(req, res, next) {
  try {
    const data = await service.report(req.user.sub, {
      parcelId: req.query.parcelId, from: req.query.from, to: req.query.to,
    });
    return success(res, data, 'Task report');
  } catch (err) { next(err); }
}

async function createTemplate(req, res, next) {
  try {
    const template = await service.createTemplate(req.user.sub, req.body);
    return success(res, { template }, 'Template saved', 201);
  } catch (err) { next(err); }
}

async function listTemplates(req, res, next) {
  try {
    return success(res, { templates: await service.listTemplates(req.user.sub) });
  } catch (err) { next(err); }
}

async function deleteTemplate(req, res, next) {
  try {
    await service.deleteTemplate(req.user.sub, req.params.id);
    return success(res, {}, 'Template deleted');
  } catch (err) { next(err); }
}

async function removeProof(req, res, next) {
  try {
    const task = await service.removeProof(req.user.sub, req.params.id, req.params.attachmentId);
    return success(res, { task }, 'Photo removed');
  } catch (err) { next(err); }
}

async function remove(req, res, next) {
  try {
    return success(res, await service.deleteTask(req.user.sub, req.params.id), 'Task deleted');
  } catch (err) { next(err); }
}

module.exports = {
  create, list, getOne, update, changeStatus, submit, approve, reject, remove,
  addSubtask, updateSubtask, removeSubtask, mySubtasks, attachProof, removeProof, report,
  completeJobStep, attachJobProof,
  createTemplate, listTemplates, deleteTemplate, listComments, addComment,
};
