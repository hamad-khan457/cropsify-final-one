/// The AI farm agent's work on a parcel, as GET /agents/inbox returns it
/// (docs/AGENT-PLAN.md): changes waiting for the landowner, and what the agent
/// did or would have done (shadow mode), each with its reason.
class AgentAction {
  final String id;
  final String parcelId;
  final String? parcelName;
  final String kind; // create_task | update_task | cancel_task | notify
  final String? category;
  final String summary;
  final String reason;
  final String? message;
  final String? taskId;
  final String? taskTitle;
  final String? dueDate; // YYYY-MM-DD
  final String verdict; // auto | approval | refused
  final String? why;
  final String status; // done | shadow | awaiting_approval | approved | rejected | expired | failed
  final String? mode; // shadow | live
  final bool simulated;
  final List<String> triggers;
  final DateTime? createdAt;
  final DateTime? expiresAt;
  final bool canDecide;

  const AgentAction({
    required this.id,
    required this.parcelId,
    this.parcelName,
    required this.kind,
    this.category,
    required this.summary,
    required this.reason,
    this.message,
    this.taskId,
    this.taskTitle,
    this.dueDate,
    required this.verdict,
    this.why,
    required this.status,
    this.mode,
    this.simulated = false,
    this.triggers = const [],
    this.createdAt,
    this.expiresAt,
    this.canDecide = false,
  });

  factory AgentAction.fromJson(Map<String, dynamic> j) => AgentAction(
        id: '${j['id']}',
        parcelId: '${j['parcelId'] ?? ''}',
        parcelName: j['parcelName'] as String?,
        kind: '${j['kind'] ?? ''}',
        category: j['category'] as String?,
        summary: '${j['summary'] ?? ''}',
        reason: '${j['reason'] ?? ''}',
        message: j['message'] as String?,
        taskId: j['taskId'] as String?,
        taskTitle: j['taskTitle'] as String?,
        dueDate: j['dueDate'] as String?,
        verdict: '${j['verdict'] ?? ''}',
        why: j['why'] as String?,
        status: '${j['status'] ?? ''}',
        mode: j['mode'] as String?,
        simulated: j['simulated'] == true,
        triggers: ((j['triggers'] as List?) ?? const []).map((t) => '$t').toList(),
        createdAt: DateTime.tryParse('${j['createdAt'] ?? ''}')?.toLocal(),
        expiresAt: DateTime.tryParse('${j['expiresAt'] ?? ''}')?.toLocal(),
        canDecide: j['canDecide'] == true,
      );

  bool get isPending => status == 'awaiting_approval';
  bool get isShadow => status == 'shadow';

  /// Expired on the phone's clock, before the server has said so.
  bool isExpiredAt(DateTime now) => isPending && expiresAt != null && !expiresAt!.isAfter(now);

  /// A short word for the timeline.
  String get statusLabel => switch (status) {
        'done' => 'Done',
        'shadow' => verdict == 'auto' ? 'Would have done' : 'Would have asked you',
        'approved' => 'Approved',
        'rejected' => 'Rejected',
        'expired' => 'Expired',
        'failed' => 'Could not be done',
        'awaiting_approval' => 'Waiting for you',
        _ => status,
      };

  /// Why the agent woke, in words.
  static String triggerLabel(String t) => switch (t) {
        'daily_review' => 'Daily review',
        'stage_change' => 'Crop stage changed',
        'weather_alert' => 'Weather alert',
        'heavy_rain' => 'Heavy rain',
        'satellite_stress' => 'Satellite stress',
        'task_overdue' => 'Task overdue',
        'budget_threshold' => 'Budget alert',
        'manual' => 'You asked',
        _ => t,
      };
}

class AgentInbox {
  final List<AgentAction> pending;
  final List<AgentAction> recent;
  const AgentInbox({this.pending = const [], this.recent = const []});

  factory AgentInbox.fromJson(Map<String, dynamic> j) => AgentInbox(
        pending: ((j['pending'] as List?) ?? const [])
            .map((a) => AgentAction.fromJson((a as Map).cast<String, dynamic>()))
            .toList(),
        recent: ((j['recent'] as List?) ?? const [])
            .map((a) => AgentAction.fromJson((a as Map).cast<String, dynamic>()))
            .toList(),
      );

  /// Approvals the signed-in person can decide: the badge count.
  int get decidable => pending.where((a) => a.canDecide).length;
}

/// POST /agents/run: the run was queued. [live] false means shadow mode.
class AgentRunStarted {
  final String runId;
  final bool live;
  const AgentRunStarted({required this.runId, required this.live});
}
