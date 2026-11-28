import '../../models.dart';

/// A task as the backend stores it (`/api/v1/tasks`).
///
/// Rows come back in snake_case, and PostgreSQL DECIMAL columns arrive as
/// strings through the pg driver, so numbers go through [_i] / [_d]. DATE columns
/// arrive as plain 'YYYY-MM-DD'; TIMESTAMPTZ as ISO 8601.
///
/// [toTaskItem] converts to the view model every task screen already renders, so
/// wiring this up did not need the screens rewritten.
class TaskModel {
  final String id;
  final String parcelId;
  final String? parcelName;
  final String title;
  final String? instructions;
  final String? successCriteria;
  final String priority;

  /// The backend's own status string, kept raw. [TaskStatus] cannot express
  /// `cancelled`, and the status is what every server-side rule is written
  /// against — mapping it away here would lose information the UI needs later.
  final String status;

  final DateTime? dueAt;
  final String source;
  final String? blockedBy;
  final String? assignedTo;
  final String? assigneeName;
  final DateTime? escalatedAt;
  final DateTime? submittedAt;
  final DateTime? approvedAt;
  final String? rejectionReason;
  final DateTime? createdAt;

  /// The disease scan this task was raised from, when it was. Completing such a
  /// task asks what was applied, so the scan's treatment record is filled in.
  final String? scanId;

  final List<SubtaskModel> subtasks;
  final List<TaskEventModel> events;

  /// The proof photos, oldest first. Only the detail endpoint lists them.
  final List<ProofPhoto> photos;
  int get attachmentCount => photos.length;

  /// Only present on the list endpoint, which counts them in SQL.
  final int? subtaskCount;
  final int? subtasksDone;

  const TaskModel({
    required this.id,
    required this.parcelId,
    required this.title,
    required this.priority,
    required this.status,
    required this.source,
    this.parcelName,
    this.instructions,
    this.successCriteria,
    this.dueAt,
    this.blockedBy,
    this.assignedTo,
    this.assigneeName,
    this.escalatedAt,
    this.submittedAt,
    this.approvedAt,
    this.rejectionReason,
    this.createdAt,
    this.scanId,
    this.subtasks = const [],
    this.events = const [],
    this.photos = const [],
    this.subtaskCount,
    this.subtasksDone,
  });

  factory TaskModel.fromJson(Map<String, dynamic> j) {
    // `subtasks`, `events` and `attachments` come from the detail endpoint only;
    // the list endpoint returns counts instead, so both shapes must parse.
    final rawSubtasks = j['subtasks'];
    final rawEvents = j['events'];
    final rawAttachments = j['attachments'];

    return TaskModel(
      id: '${j['id']}',
      parcelId: '${j['parcel_id']}',
      parcelName: j['parcel_name'] as String?,
      title: j['title'] as String? ?? '',
      instructions: j['instructions'] as String?,
      successCriteria: j['success_criteria'] as String?,
      priority: j['priority'] as String? ?? 'medium',
      status: j['status'] as String? ?? 'pending',
      dueAt: _date(j['due_at']),
      source: j['source'] as String? ?? 'landowner',
      blockedBy: j['blocked_by'] as String?,
      assignedTo: j['assigned_to'] as String?,
      assigneeName: j['assignee_name'] as String?,
      escalatedAt: _date(j['escalated_at']),
      submittedAt: _date(j['submitted_at']),
      approvedAt: _date(j['approved_at']),
      rejectionReason: j['rejection_reason'] as String?,
      createdAt: _date(j['created_at']),
      scanId: j['scan_id'] as String?,
      subtasks: rawSubtasks is List
          ? rawSubtasks
              .whereType<Map>()
              .map((s) => SubtaskModel.fromJson(s.cast<String, dynamic>()))
              .toList()
          : const [],
      events: rawEvents is List
          ? rawEvents
              .whereType<Map>()
              .map((e) => TaskEventModel.fromJson(e.cast<String, dynamic>()))
              .toList()
          : const [],
      photos: rawAttachments is List
          ? rawAttachments
              .whereType<Map>()
              .map((a) => ProofPhoto.fromJson(a.cast<String, dynamic>()))
              .toList()
          : const [],
      subtaskCount: _i(j['subtask_count']),
      subtasksDone: _i(j['subtasks_done']),
    );
  }

  bool get isOverdue =>
      dueAt != null &&
      dueAt!.isBefore(DateTime.now()) &&
      const ['pending', 'in_progress', 'needs_redo'].contains(status);

  bool get isEscalated => escalatedAt != null;

  /// Raised by the satellite, weather or calendar agents rather than by a person.
  /// The manager screens badge these differently (FR5.15).
  bool get isAutomatic =>
      const ['satellite', 'weather', 'calendar', 'disease'].contains(source);

  /// The view model the existing task screens render.
  TaskItem toTaskItem() {
    return TaskItem(
      id: id,
      title: title,
      parcel: parcelName ?? '—',
      mgr: assigneeName ?? 'Unassigned',
      status: _status(status),
      // The screens show a proof count; the detail endpoint is the only one that
      // knows it, so a list row reports 0 until the task is opened.
      proof: attachmentCount,
      when: submittedAt != null ? _shortDate(submittedAt!) : '',
      gps: '',
      priority: _priority(priority),
      due: dueAt != null ? _shortDate(dueAt!) : '',
      from: source,
      details: instructions ?? '',
      successCriteria: successCriteria ?? '',
      worker: '',
      subtasks: subtasks.map((s) => s.toSubtask()).toList(),
    );
  }

  static TaskStatus _status(String raw) => switch (raw) {
        'pending' => TaskStatus.assigned,
        'in_progress' => TaskStatus.inProgress,
        'done' => TaskStatus.done,
        'pending_review' => TaskStatus.pendingReview,
        'approved' => TaskStatus.approved,
        'needs_redo' => TaskStatus.rejected,
        // No view-model equivalent for `cancelled`; it reads closest to rejected.
        // `status` on the model keeps the true value for anything that needs it.
        'cancelled' => TaskStatus.rejected,
        _ => TaskStatus.assigned,
      };

  /// The wire value for a [TaskStatus] the manager may set directly. Approval,
  /// rejection and cancellation go through their own endpoints.
  static String? wireStatus(TaskStatus s) => switch (s) {
        TaskStatus.assigned => 'pending',
        TaskStatus.inProgress => 'in_progress',
        TaskStatus.done => 'done',
        _ => null,
      };

  static Priority _priority(String raw) => switch (raw) {
        'high' => Priority.high,
        'low' => Priority.low,
        _ => Priority.medium,
      };
}

class SubtaskModel {
  final String id;
  final String taskId;
  final String title;
  final String? details;
  final String? assignedWorkerId;
  final String? assignedWorkerName;
  final bool isDone;
  final DateTime? doneAt;

  const SubtaskModel({
    required this.id,
    required this.taskId,
    required this.title,
    required this.isDone,
    this.details,
    this.assignedWorkerId,
    this.assignedWorkerName,
    this.doneAt,
  });

  factory SubtaskModel.fromJson(Map<String, dynamic> j) => SubtaskModel(
        id: '${j['id']}',
        taskId: '${j['task_id']}',
        title: j['title'] as String? ?? '',
        details: j['details'] as String?,
        assignedWorkerId: j['assigned_worker_id'] as String?,
        assignedWorkerName: j['assigned_worker_name'] as String?,
        isDone: j['is_done'] == true,
        doneAt: _date(j['done_at']),
      );

  Subtask toSubtask() => Subtask(
        id: id,
        title: title,
        details: details ?? '',
        done: isDone,
        workerId: assignedWorkerId,
        workerName: assignedWorkerName,
      );
}

/// One proof photo on a task: the attachment id to fetch it by, and where and
/// when the phone said it was taken.
class ProofPhoto {
  final String id;
  final double? lat;
  final double? lng;
  final DateTime? capturedAt;
  final DateTime? createdAt;

  const ProofPhoto({required this.id, this.lat, this.lng, this.capturedAt, this.createdAt});

  factory ProofPhoto.fromJson(Map<String, dynamic> j) => ProofPhoto(
        id: '${j['id']}',
        lat: double.tryParse('${j['client_lat']}'),
        lng: double.tryParse('${j['client_lng']}'),
        capturedAt: _date(j['client_captured_at']),
        createdAt: _date(j['created_at']),
      );
}

/// A worker's own job, from `GET /tasks/subtasks/mine`: one subtask plus the
/// parts of its task a worker needs, since they cannot open the task itself.
class WorkerJobModel {
  final String id;
  final String taskId;
  final String title;
  final String? details;
  final bool isDone;
  final String taskTitle;
  final String taskStatus;
  final String priority;
  final DateTime? dueAt;
  final String? parcelName;

  /// The parent task's Google Maps directions link, when it has one — a
  /// satellite zone the worker is sent to look at (M3 FE-4). Server-derived.
  final String? navigateUrl;

  /// The job's steps, split by the server (FR5.18), and how many are ticked.
  /// The server decides the count, because completion depends on it.
  final List<String> steps;
  final int stepsDone;

  /// The photo of the finished job is on it (FR5.20), and where it was taken:
  /// on the parcel, off it, or not checkable (null).
  final bool hasProof;
  final bool? proofWithinParcel;

  const WorkerJobModel({
    required this.id,
    required this.taskId,
    required this.title,
    required this.isDone,
    required this.taskTitle,
    required this.taskStatus,
    required this.priority,
    this.details,
    this.dueAt,
    this.parcelName,
    this.navigateUrl,
    this.steps = const [],
    this.stepsDone = 0,
    this.hasProof = false,
    this.proofWithinParcel,
  });

  factory WorkerJobModel.fromJson(Map<String, dynamic> j) => WorkerJobModel(
        id: '${j['id']}',
        taskId: '${j['task_id']}',
        title: j['title'] as String? ?? '',
        details: j['details'] as String?,
        isDone: j['is_done'] == true,
        taskTitle: j['task_title'] as String? ?? '',
        taskStatus: j['task_status'] as String? ?? 'pending',
        priority: j['priority'] as String? ?? 'medium',
        dueAt: _date(j['due_at']),
        parcelName: j['parcel_name'] as String?,
        navigateUrl: j['navigate_url'] as String?,
        steps: (j['steps'] as List? ?? const []).map((s) => '$s').toList(),
        stepsDone: (j['steps_done'] as num?)?.toInt() ?? 0,
        hasProof: j['has_proof'] == true,
        proofWithinParcel: j['proof_within_parcel'] as bool?,
      );

  /// The worker screens' view model. The job's own text is shown in both
  /// languages as written: there is no translation layer, and inventing an Urdu
  /// rendering of someone's instruction would be worse than showing theirs.
  WorkerTaskModel toWorkerTask() {
    final instructions = [
      taskTitle,
      if ((details ?? '').trim().isNotEmpty) details!.trim(),
    ].join('\n\n');
    return WorkerTaskModel(
      id: id,
      titleEn: title,
      titleUr: title,
      parcelEn: parcelName ?? '—',
      parcelUr: parcelName ?? '—',
      priority: switch (priority) {
        'high' || 'urgent' => Priority.high,
        'low' => Priority.low,
        _ => Priority.medium,
      },
      status: taskStatus == 'approved'
          ? TaskStatus.approved
          : (isDone ? TaskStatus.done : TaskStatus.assigned),
      insEn: instructions,
      insUr: instructions,
      navigateUrl: navigateUrl,
      live: true,
      steps: steps,
      stepsDone: stepsDone,
      hasProof: hasProof,
      proofWithinParcel: proofWithinParcel,
    );
  }
}

/// One entry from the task's append-only lifecycle log (FR5.10).
class TaskEventModel {
  final String id;
  final String action;
  final String? fromStatus;
  final String? toStatus;
  final String? note;
  final DateTime? createdAt;

  const TaskEventModel({
    required this.id,
    required this.action,
    this.fromStatus,
    this.toStatus,
    this.note,
    this.createdAt,
  });

  factory TaskEventModel.fromJson(Map<String, dynamic> j) => TaskEventModel(
        id: '${j['id']}',
        action: j['action'] as String? ?? '',
        fromStatus: j['from_status'] as String?,
        toStatus: j['to_status'] as String?,
        note: j['note'] as String?,
        createdAt: _date(j['created_at']),
      );
}

DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();

int? _i(dynamic v) => v == null ? null : int.tryParse(v.toString());

/// '14 Mar' — the compact form the task cards use.
String _shortDate(DateTime d) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
                  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${d.day} ${months[d.month - 1]}';
}
