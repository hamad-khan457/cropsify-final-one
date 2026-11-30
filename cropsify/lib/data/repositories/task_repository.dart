import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/task_model.dart';
import '../models/task_comment_model.dart';
import '../models/task_report_model.dart';
import '../models/task_template_model.dart';

/// Wraps `/tasks`.
///
/// Who may do what is decided per parcel on the server, not by role — a
/// landowner on one parcel is a stranger on another — so there is nothing to
/// gate here. Every call throws [AppException] on failure, and the server's
/// state machine is the authority on which transitions are legal: this class
/// sends the intent and lets a 422 come back if it is not allowed.
class TaskRepository {
  final ApiService _api;
  TaskRepository([ApiService? api]) : _api = api ?? ApiService();

  /// Tasks across every parcel the signed-in user can reach.
  ///
  /// [statuses] is repeated as `?status=a&status=b`, which is how the backend's
  /// validator reads it.
  Future<List<TaskModel>> list({
    String? parcelId,
    List<String>? statuses,
    String? assignedTo,
    bool overdueOnly = false,
    int limit = 50,
    int offset = 0,
  }) async {
    final query = <String>[
      if (parcelId != null) 'parcelId=$parcelId',
      if (assignedTo != null) 'assignedTo=$assignedTo',
      if (overdueOnly) 'overdue=true',
      'limit=$limit',
      'offset=$offset',
      ...?statuses?.map((s) => 'status=$s'),
    ];
    final res = await _api.authGet('${ApiConfig.tasks}?${query.join('&')}');
    final list = (res['data'] as Map<String, dynamic>)['tasks'] as List? ?? const [];
    return list
        .map((t) => TaskModel.fromJson(t as Map<String, dynamic>))
        .toList();
  }

  /// One task with its subtasks, attachments and full lifecycle log.
  Future<TaskModel> getById(String id) async {
    final res = await _api.authGet(ApiConfig.task(id));
    return _task(res);
  }

  /// The task's comment thread, oldest first (M5 FE-3).
  Future<List<TaskComment>> comments(String taskId) async {
    final res = await _api.authGet(ApiConfig.taskComments(taskId));
    return [
      for (final c in ((res['data'] as Map)['comments'] as List?) ?? const [])
        TaskComment.fromJson((c as Map).cast<String, dynamic>()),
    ];
  }

  Future<TaskComment> addComment(String taskId, String body) async {
    final res = await _api.authPost(ApiConfig.taskComments(taskId), {'body': body.trim()});
    return TaskComment.fromJson(((res['data'] as Map)['comment'] as Map).cast<String, dynamic>());
  }

  // ---- Templates (M5 FE-6): the caller's own saved task forms ----

  Future<List<TaskTemplate>> templates() async {
    final res = await _api.authGet(ApiConfig.taskTemplates);
    final list = ((res['data'] as Map)['templates'] as List?) ?? const [];
    return [for (final t in list) TaskTemplate.fromJson((t as Map).cast<String, dynamic>())];
  }

  Future<TaskTemplate> saveTemplate({
    required String title,
    String? instructions,
    String? successCriteria,
    String priority = 'medium',
  }) async {
    final res = await _api.authPost(ApiConfig.taskTemplates, {
      'title': title.trim(),
      if (instructions != null && instructions.trim().isNotEmpty) 'instructions': instructions.trim(),
      if (successCriteria != null && successCriteria.trim().isNotEmpty)
        'successCriteria': successCriteria.trim(),
      'priority': priority,
    });
    return TaskTemplate.fromJson(((res['data'] as Map)['template'] as Map).cast<String, dynamic>());
  }

  Future<void> deleteTemplate(String id) => _api.authDelete(ApiConfig.taskTemplate(id));

  Future<TaskModel> create({
    required String parcelId,
    required String title,
    String? instructions,
    String? successCriteria,
    String? assignedTo,
    String priority = 'medium',
    DateTime? dueAt,
    String? blockedBy,
    String recurrence = 'none',
    String? scanId,
  }) async {
    final res = await _api.authPost(ApiConfig.tasks, {
      'parcelId': parcelId,
      'title': title.trim(),
      if (instructions != null && instructions.trim().isNotEmpty)
        'instructions': instructions.trim(),
      if (successCriteria != null && successCriteria.trim().isNotEmpty)
        'successCriteria': successCriteria.trim(),
      if (assignedTo != null) 'assignedTo': assignedTo,
      'priority': priority,
      if (dueAt != null) 'dueAt': dueAt.toUtc().toIso8601String(),
      if (blockedBy != null) 'blockedBy': blockedBy,
      if (recurrence != 'none') 'recurrence': recurrence,
      // Makes it a disease task linked to the scan; the server checks the scan
      // is on this parcel and sets the source itself.
      if (scanId != null) 'scanId': scanId,
    });
    return _task(res);
  }

  Future<TaskModel> update(
    String id, {
    String? title,
    String? instructions,
    String? successCriteria,
    String? priority,
    DateTime? dueAt,
    String? assignedTo,
  }) async {
    final res = await _api.authPatch(ApiConfig.task(id), {
      if (title != null) 'title': title.trim(),
      if (instructions != null) 'instructions': instructions.trim(),
      if (successCriteria != null) 'successCriteria': successCriteria.trim(),
      if (priority != null) 'priority': priority,
      if (dueAt != null) 'dueAt': dueAt.toUtc().toIso8601String(),
      if (assignedTo != null) 'assignedTo': assignedTo,
    });
    return _task(res);
  }

  /// Move the task along. Only `pending`, `in_progress` and `done` are settable
  /// this way; anything else comes back 403 or 422 from the server.
  Future<TaskModel> setStatus(String id, String status, {String? note}) async {
    final res = await _api.authPatch(ApiConfig.taskStatus(id), {
      'status': status,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    });
    return _task(res);
  }

  /// Submit for the landowner's review. Refused with 422 unless at least one
  /// proof photo is attached (FR5.17).
  Future<TaskModel> submit(String id, {String? note, String? idempotencyKey}) async {
    final res = await _api.authPost(ApiConfig.taskSubmit(id), {
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    }, idempotencyKey: idempotencyKey);
    return _task(res);
  }

  Future<TaskModel> approve(String id, {String? note}) async {
    final res = await _api.authPost(ApiConfig.taskApprove(id), {
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    });
    return _task(res);
  }

  /// A reason is mandatory (FR5.9) — the server returns a field error on
  /// `reason` without one.
  Future<TaskModel> reject(String id, String reason) async {
    final res = await _api.authPost(ApiConfig.taskReject(id), {'reason': reason.trim()});
    return _task(res);
  }

  Future<SubtaskModel> addSubtask(
    String taskId, {
    required String title,
    String? details,
    String? assignedWorkerId,
  }) async {
    final res = await _api.authPost(ApiConfig.taskSubtasks(taskId), {
      'title': title.trim(),
      if (details != null && details.trim().isNotEmpty) 'details': details.trim(),
      if (assignedWorkerId != null) 'assignedWorkerId': assignedWorkerId,
    });
    final data = res['data'] as Map<String, dynamic>;
    return SubtaskModel.fromJson(data['subtask'] as Map<String, dynamic>);
  }

  Future<SubtaskModel> setSubtaskDone(String subtaskId, bool done, {String? idempotencyKey}) async {
    final res = await _api.authPatch(ApiConfig.subtask(subtaskId), {'isDone': done},
        idempotencyKey: idempotencyKey);
    final data = res['data'] as Map<String, dynamic>;
    return SubtaskModel.fromJson(data['subtask'] as Map<String, dynamic>);
  }

  /// Tick step [step] of the worker's own job (FR5.18). Out of order is a 409
  /// (`STEP_LOCKED`); a step already ticked is answered, so a retry is harmless.
  Future<WorkerJobModel> completeJobStep(String subtaskId, int step, {String? idempotencyKey}) async {
    final res = await _api.authPost(ApiConfig.subtaskSteps(subtaskId), {'step': step},
        idempotencyKey: idempotencyKey);
    return WorkerJobModel.fromJson((res['data'] as Map<String, dynamic>)['subtask'] as Map<String, dynamic>);
  }

  /// The photo of the finished job (FR5.20): uploaded as task proof with its
  /// GPS fix, then put on the job — two requests, like the manager's proof, so
  /// a photo that uploaded but did not link can be linked again.
  Future<WorkerJobModel> attachJobProof(
    String subtaskId,
    String filePath, {
    required double lat,
    required double lng,
    DateTime? capturedAt,
    String? uploadKey,
    String? linkKey,
  }) async {
    final upload = await _api.authPostFile(
      ApiConfig.attachments,
      filePath,
      fieldName: 'file',
      fields: {
        'kind': 'task_proof',
        'lat': '$lat',
        'lng': '$lng',
        'capturedAt': (capturedAt ?? DateTime.now()).toUtc().toIso8601String(),
      },
      idempotencyKey: uploadKey,
    );
    final attachment = (upload['data'] as Map<String, dynamic>)['attachment'] as Map<String, dynamic>;
    final res = await _api.authPost(ApiConfig.subtaskProof(subtaskId), {'attachmentId': attachment['id']},
        idempotencyKey: linkKey);
    return WorkerJobModel.fromJson((res['data'] as Map<String, dynamic>)['subtask'] as Map<String, dynamic>);
  }

  /// The signed-in worker's own jobs: subtasks assigned to their login. Needs
  /// no parcel access, which a worker does not have.
  Future<List<WorkerJobModel>> mySubtasks() async {
    final res = await _api.authGet(ApiConfig.mySubtasks);
    final list = (res['data'] as Map<String, dynamic>)['subtasks'] as List? ?? const [];
    return list.map((j) => WorkerJobModel.fromJson(j as Map<String, dynamic>)).toList();
  }

  Future<void> removeSubtask(String subtaskId) =>
      _api.authDelete(ApiConfig.subtask(subtaskId));

  /// Give a subtask to a worker of the parcel. The server refuses anyone else
  /// with a field error on `assignedWorkerId`.
  Future<SubtaskModel> assignSubtask(String subtaskId, String workerUserId) async {
    final res = await _api.authPatch(ApiConfig.subtask(subtaskId), {'assignedWorkerId': workerUserId});
    final data = res['data'] as Map<String, dynamic>;
    return SubtaskModel.fromJson(data['subtask'] as Map<String, dynamic>);
  }

  /// Take one of your own proof photos off a task, while it is still with you.
  Future<TaskModel> removeProof(String taskId, String attachmentId) async {
    final res = await _api.authDelete(ApiConfig.taskAttachment(taskId, attachmentId));
    return _task(res);
  }

  /// Delete a task nobody has worked on yet. 409 once there is any work on it -
  /// cancel it instead (setStatus 'cancelled').
  Future<void> delete(String id) => _api.authDelete(ApiConfig.task(id));

  /// Upload a photo and attach it as proof, in two steps the way the backend
  /// expects: upload first, then link. Split so a flaky connection cannot lose
  /// both — a photo that uploaded but did not attach can be attached again.
  ///
  /// [capturedAt]: when the photo was taken — for a queued photo that is not
  /// now. [uploadKey] / [linkKey]: idempotency keys for the two requests.
  Future<TaskModel> attachProof(
    String taskId,
    String filePath, {
    double? lat,
    double? lng,
    DateTime? capturedAt,
    String? uploadKey,
    String? linkKey,
  }) async {
    final upload = await _api.authPostFile(
      ApiConfig.attachments,
      filePath,
      // The attachments endpoint reads the file from `file`, and refuses an
      // upload whose `kind` is not one it knows.
      fieldName: 'file',
      fields: {
        'kind': 'task_proof',
        if (lat != null) 'lat': '$lat',
        if (lng != null) 'lng': '$lng',
        'capturedAt': (capturedAt ?? DateTime.now()).toUtc().toIso8601String(),
      },
      idempotencyKey: uploadKey,
    );
    final attachment =
        (upload['data'] as Map<String, dynamic>)['attachment'] as Map<String, dynamic>;

    final res = await _api.authPost(ApiConfig.taskAttachments(taskId), {
      'attachmentId': attachment['id'],
    }, idempotencyKey: linkKey);
    return _task(res);
  }

  /// Completion rate, average turnaround, overdue counts, recurring late tasks
  /// and who raised the work (M5 FE-9).
  Future<TaskReport> report({String? parcelId}) async {
    final res = await _api.authGet(
      parcelId == null ? ApiConfig.taskReports : '${ApiConfig.taskReports}?parcelId=$parcelId',
    );
    return TaskReport.fromJson(res['data'] as Map<String, dynamic>);
  }

  TaskModel _task(Map<String, dynamic> res) {
    final data = res['data'] as Map<String, dynamic>;
    return TaskModel.fromJson(data['task'] as Map<String, dynamic>);
  }
}
