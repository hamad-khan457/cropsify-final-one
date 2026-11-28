const { Router } = require('express');
const controller = require('./task.controller');
const v = require('./task.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { idempotent } = require('../../middleware/idempotency.middleware');

const router = Router();

router.use(authenticate);

// No role guards here on purpose. Who may do what is decided per parcel by
// parcel.access — a landowner on one parcel is a stranger on another, and a role
// check would answer the wrong question. The service enforces it.

// ── Collections. Declared before '/:id' so they are not read as task ids. ────
router.get('/templates',           controller.listTemplates);
router.post('/templates',          v.templateValidator, validate, controller.createTemplate);
router.delete('/templates/:id',    v.taskIdValidator,   validate, controller.deleteTemplate);
router.get('/reports',             v.reportValidator,   validate, controller.report);

// ── Subtasks, addressed by their own id ─────────────────────────────────────
// A worker's own jobs. Declared before '/subtasks/:id' so "mine" is not an id.
router.get('/subtasks/mine',       controller.mySubtasks);
router.patch('/subtasks/:id',      idempotent, v.updateSubtaskValidator, validate, controller.updateSubtask);
// The worker finishing their own job: each step in order, then the photo (FR5.18, FR5.20).
router.post('/subtasks/:id/steps', idempotent, v.jobStepValidator,       validate, controller.completeJobStep);
router.post('/subtasks/:id/proof', idempotent, v.jobProofValidator,      validate, controller.attachJobProof);
router.delete('/subtasks/:id',     v.subtaskIdValidator,     validate, controller.removeSubtask);

// ── Tasks ───────────────────────────────────────────────────────────────────
router.get('/',                    v.listTasksValidator,  validate, controller.list);
router.post('/',                   v.createTaskValidator, validate, controller.create);
router.get('/:id',                 v.taskIdValidator,     validate, controller.getOne);
router.get('/:id/comments',        v.taskIdValidator,     validate, controller.listComments);
router.post('/:id/comments',       v.commentValidator,    validate, controller.addComment);
router.patch('/:id',               v.updateTaskValidator, validate, controller.update);
router.delete('/:id',              v.taskIdValidator,     validate, controller.remove);

router.patch('/:id/status',        v.statusValidator,     validate, controller.changeStatus);
router.post('/:id/submit',         idempotent, v.submitValidator,     validate, controller.submit);
router.post('/:id/approve',        v.submitValidator,     validate, controller.approve);
router.post('/:id/reject',         v.rejectValidator,     validate, controller.reject);

router.post('/:id/subtasks',       v.subtaskValidator,      validate, controller.addSubtask);
router.post('/:id/attachments',    idempotent, v.attachProofValidator,  validate, controller.attachProof);
router.delete('/:id/attachments/:attachmentId', v.removeProofValidator, validate, controller.removeProof);

module.exports = router;
