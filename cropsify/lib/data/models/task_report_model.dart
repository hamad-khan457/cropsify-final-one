/// GET /tasks/reports (M5 FE-9): how the landowner's tasks are going.
///
/// Every figure is the server's: completion is approved over all tasks in the
/// window, turnaround is hours from creation to approval for approved work only.
class TaskReport {
  final int total;
  final int approved;
  final int cancelled;

  /// Finished by the manager, waiting for the landowner's review.
  final int inReview;
  final int overdue;
  final int escalated;

  /// Null when there are no tasks: "no work yet" is not "0% done".
  final int? completionRate;

  /// Null until a task has been approved.
  final double? avgHoursToApprove;

  /// Titles that recur and keep running late (tasks have no type column).
  final List<DelayedTaskType> mostDelayed;

  /// Who raised the work: landowner, manager, or a system agent.
  final List<TaskSourceCount> bySource;

  const TaskReport({
    required this.total,
    this.approved = 0,
    this.cancelled = 0,
    this.inReview = 0,
    this.overdue = 0,
    this.escalated = 0,
    this.completionRate,
    this.avgHoursToApprove,
    this.mostDelayed = const [],
    this.bySource = const [],
  });

  factory TaskReport.fromJson(Map<String, dynamic> j) => TaskReport(
        total: _i(j['total']) ?? 0,
        approved: _i(j['approved']) ?? 0,
        cancelled: _i(j['cancelled']) ?? 0,
        inReview: _i(j['inReview']) ?? 0,
        overdue: _i(j['overdue']) ?? 0,
        escalated: _i(j['escalated']) ?? 0,
        completionRate: _i(j['completionRate']),
        avgHoursToApprove: _d(j['avgHoursToApprove']),
        mostDelayed: [
          for (final d in (j['mostDelayed'] as List?) ?? const [])
            DelayedTaskType.fromJson((d as Map).cast<String, dynamic>()),
        ],
        bySource: [
          for (final s in (j['bySource'] as List?) ?? const [])
            TaskSourceCount.fromJson((s as Map).cast<String, dynamic>()),
        ],
      );

  /// Open work: everything not yet approved or cancelled.
  int get open => total - approved - cancelled;
}

class DelayedTaskType {
  final String title;
  final int total;
  final int escalated;
  final double? avgHours;
  const DelayedTaskType({required this.title, required this.total, this.escalated = 0, this.avgHours});

  factory DelayedTaskType.fromJson(Map<String, dynamic> j) => DelayedTaskType(
        title: (j['title'] as String?) ?? '',
        total: _i(j['total']) ?? 0,
        escalated: _i(j['escalated']) ?? 0,
        avgHours: _d(j['avgHours']),
      );
}

class TaskSourceCount {
  final String source;
  final int total;
  final int approved;
  const TaskSourceCount({required this.source, required this.total, this.approved = 0});

  factory TaskSourceCount.fromJson(Map<String, dynamic> j) => TaskSourceCount(
        source: (j['source'] as String?) ?? '',
        total: _i(j['total']) ?? 0,
        approved: _i(j['approved']) ?? 0,
      );

  /// The source as a landowner would say it.
  String get label => switch (source) {
        'landowner' => 'You',
        'manager' => 'Manager',
        'calendar' => 'Crop calendar',
        'satellite' => 'Satellite agent',
        'weather' => 'Weather agent',
        'disease' => 'Disease scans',
        _ => source,
      };
}

int? _i(Object? v) => v == null ? null : (v is num ? v.toInt() : int.tryParse('$v'));
double? _d(Object? v) => v == null ? null : (v is num ? v.toDouble() : double.tryParse('$v'));
