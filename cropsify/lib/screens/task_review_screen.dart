import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/task_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
import '../widgets/task_comments.dart';
import '../widgets/maps_link.dart';
import '../widgets/task_instructions.dart';
import '../widgets/proof_photos.dart';

/// The landowner's view of one task, whatever stage it is at.
///
///   with the manager (new, started, sent back)  →  edit it, or delete / cancel it
///   submitted                                   →  look at the photos, approve or send back
///   approved / cancelled                        →  the record, read-only
///
/// A real task is read from the server (photos, who each job went to, the log);
/// a sample task, before sign-in, keeps the demo's placeholder proof.
class TaskReviewScreen extends StatefulWidget {
  final TaskItem task;
  const TaskReviewScreen({super.key, required this.task});
  @override
  State<TaskReviewScreen> createState() => _TaskReviewScreenState();
}

class _TaskReviewScreenState extends State<TaskReviewScreen> {
  bool rejecting = false;
  final feedback = TextEditingController();
  bool _saving = false;

  late final bool _live = context.read<AppState>().isLiveTask(widget.task);
  TaskModel? _detail;

  @override
  void initState() {
    super.initState();
    if (_live) _load();
  }

  @override
  void dispose() {
    feedback.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await context.read<AppState>().taskDetail(widget.task.id);
      if (mounted) setState(() => _detail = d);
    } catch (e) {
      if (mounted) showToast(context, e is AppException ? e.message : 'Could not load the task.');
    }
  }

  /// What stage the task is at, from the server's own status.
  String? get _status => _live ? _detail?.status : null;
  bool get _awaitingReview => _live ? _status == 'pending_review' : true;
  bool get _withManager => const ['pending', 'in_progress', 'done', 'needs_redo'].contains(_status);

  /// Approve on the server, and only leave the screen once it has agreed.
  ///
  /// The state is updated optimistically in AppState so the card responds at
  /// once, but popping before the call returns would hide a refusal — the
  /// landowner would walk away believing they had approved work that is still
  /// sitting in the queue.
  Future<void> _approve() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await context.read<AppState>().approveTask(widget.task);
      if (!mounted) return;
      showToast(context, 'Task approved');
      Navigator.of(context).pop();
    } on AppException catch (e) {
      if (!mounted) return;
      showToast(context, e.errorFor('status') ?? e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmReject() async {
    if (_saving) return;
    if (feedback.text.trim().isEmpty) {
      showToast(context, 'Feedback is required to reject');
      return;
    }
    setState(() => _saving = true);
    try {
      // The server requires the reason too (FR5.9) and returns a field error on
      // `reason` without one.
      await context.read<AppState>().rejectTask(widget.task, reason: feedback.text);
      if (!mounted) return;
      showToast(context, 'Sent back for redo — manager notified');
      Navigator.of(context).pop();
    } on AppException catch (e) {
      if (!mounted) return;
      showToast(context, e.errorFor('reason') ?? e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit() async {
    final d = _detail;
    if (d == null) return;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: const Color(0x8C101A14),
      builder: (_) => _EditTaskSheet(task: widget.task, detail: d),
    );
    if (saved == true && mounted) {
      showToast(context, 'Task updated — the manager has been told');
      await _load();
    }
  }

  /// Delete outright while nobody has worked on it; once there is work on it the
  /// server refuses (409) and the honest alternative is to cancel, keeping the log.
  Future<void> _delete() async {
    final app = context.read<AppState>();
    final sure = await _confirm('Delete this task?',
        'It is removed and the manager is told. This cannot be undone.', 'Delete');
    if (!sure || !mounted) return;
    setState(() => _saving = true);
    try {
      await app.deleteTask(widget.task);
      if (!mounted) return;
      showToast(context, 'Task deleted');
      Navigator.of(context).pop();
    } on AppException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 409 || e.statusCode == 422) {
        final cancel = await _confirm('Work has started on this task',
            '${e.message}\n\nCancelling stops it and keeps its photos and history.', 'Cancel task');
        if (cancel && mounted) await _cancel(app);
      } else {
        showToast(context, e.message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _cancel(AppState app) async {
    try {
      await app.cancelTask(widget.task);
      if (!mounted) return;
      showToast(context, 'Task cancelled — the manager has been told');
      Navigator.of(context).pop();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Back')),
            TextButton(onPressed: () => Navigator.of(d).pop(true), child: Text(action)),
          ],
        ),
      ) ??
      false;

  static String _statusLabel(String s) => switch (s) {
        'pending' => 'Assigned — not started',
        'in_progress' => 'In progress',
        'done' => 'Done — not yet submitted',
        'pending_review' => 'Waiting for your review',
        'needs_redo' => 'Sent back for redo',
        'approved' => 'Approved',
        'cancelled' => 'Cancelled',
        _ => s,
      };

  static MTone _statusTone(String s) => switch (s) {
        'pending_review' => MTone.amber,
        'approved' => MTone.leaf,
        'needs_redo' || 'cancelled' => MTone.clay,
        _ => MTone.slate,
      };

  TextStyle get _cardHead => MText.body(weight: FontWeight.w600).copyWith(fontSize: 16);

  @override
  Widget build(BuildContext context) {
    final t = widget.task;
    final d = _detail;
    final status = _status;
    final criteria = d?.successCriteria ?? t.successCriteria;
    final instructions = d?.instructions ?? t.details;
    final doneJobs = d?.subtasks.where((s) => s.isDone).length ?? 0;

    return MPage(
      title: _awaitingReview ? 'Review task' : 'Task',
      onRefresh: _live ? _load : null,
      bottom: _bottomBar(d),
      children: [
        // What the task is, where, and who has it.
        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(spacing: 6, runSpacing: 6, children: [
                MPill(status == null ? t.status.label : _statusLabel(status),
                    tone: status == null ? t.status.tone : _statusTone(status)),
                MPill(t.priority.label, tone: t.priority.tone),
              ]),
              const SizedBox(height: 12),
              Text(d?.title ?? t.title, style: MText.pageTitle()),
              const SizedBox(height: 10),
              Wrap(spacing: 14, runSpacing: 4, children: [
                MMeta(Icons.place_outlined, t.parcel),
                MMeta(Icons.person_outline, t.mgr),
                if (t.due.isNotEmpty) MMeta(Icons.event_outlined, 'Due ${t.due}'),
              ]),
            ],
          ),
        ),

        if (_live && d == null) const MBanner('Loading the task…', icon: Icons.hourglass_empty),

        if (status == 'needs_redo' && (d?.rejectionReason ?? '').isNotEmpty)
          MBanner('You sent it back: ${d!.rejectionReason}', kind: MBannerKind.error, icon: Icons.replay),

        // The proof the manager sent.
        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                const MIconBadge(Icons.photo_library_rounded, size: 36),
                const SizedBox(width: 10),
                Expanded(child: Text('Photo proof', style: _cardHead)),
                if (d != null)
                  Text('${d.photos.length} photo${d.photos.length == 1 ? '' : 's'}', style: MText.secondary()),
              ]),
              const SizedBox(height: 12),
              if (!_live)
                Row(
                  children: [
                    Expanded(child: _photo(const Color(0xFF3A4E3E), t.gps, mirrored: false)),
                    const SizedBox(width: 8),
                    Expanded(child: _photo(const Color(0xFF44583C), t.when, mirrored: true)),
                  ],
                )
              else if (d != null && d.photos.isNotEmpty) ...[
                ProofPhotoStrip(photos: d.photos),
                const SizedBox(height: 8),
                Text('Tap a photo to see it full size.', style: MText.secondary()),
              ] else if (d != null)
                Text('No photos yet. The manager adds them before submitting.', style: MText.secondary()),
            ],
          ),
        ),

        // The criteria the landowner actually set. This used to be one invented
        // sentence shown on every task — the reviewer's whole basis for approving
        // or rejecting somebody's day of work, made up. When none was set, say
        // so: an empty standard is a reason to look at the photos, not a reason
        // to be told a fake one.
        MCard(
          color: criteria.isEmpty ? MColors.quiet : MColors.leafWash,
          outlined: criteria.isEmpty,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(criteria.isEmpty ? Icons.info_outline_rounded : Icons.verified_rounded,
                  size: 22, color: criteria.isEmpty ? MColors.muted : MColors.forest),
              const SizedBox(width: 10),
              Expanded(
                child: criteria.isEmpty
                    ? Text(
                        'No success criteria were set for this task. Judge it on '
                        'the instructions and the proof above.',
                        style: MText.secondary(),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Success criteria', style: MText.body(color: MColors.forest, weight: FontWeight.w600)),
                          const SizedBox(height: 4),
                          Text(criteria, style: MText.body(color: MColors.body).copyWith(fontSize: 14)),
                        ],
                      ),
              ),
            ],
          ),
        ),

        if (instructions.isNotEmpty)
          MCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const MIconBadge(Icons.description_rounded, size: 36),
                    const SizedBox(width: 10),
                    Expanded(child: Text('Instructions given', style: _cardHead)),
                    if (findMapsLink(instructions) case final maps?) MapsChip(url: maps),
                  ],
                ),
                const SizedBox(height: 10),
                TaskInstructions(text: instructions),
              ],
            ),
          ),

        if (d != null && d.subtasks.isNotEmpty)
          MCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const MIconBadge(Icons.checklist_rounded, size: 36),
                  const SizedBox(width: 10),
                  Expanded(child: Text('Jobs', style: _cardHead)),
                  Text('$doneJobs of ${d.subtasks.length}',
                      style: MText.secondary(color: MColors.ink, weight: FontWeight.w600)),
                ]),
                const SizedBox(height: 10),
                MProgressBar(doneJobs / d.subtasks.length),
                const SizedBox(height: 6),
                for (final s in d.subtasks)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Icon(s.isDone ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                            size: 20, color: s.isDone ? MColors.forest : MColors.line),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(s.title,
                              style: MText.body(
                                  color: s.isDone ? MColors.muted : MColors.ink, weight: FontWeight.w500)
                                  .copyWith(fontSize: 14)),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: MPill(s.assignedWorkerName ?? 'Unassigned',
                              tone: s.assignedWorkerName == null ? MTone.neutral : MTone.slate),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),

        if (d != null && d.events.isNotEmpty)
          MCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const MIconBadge(Icons.history_rounded, size: 36, tone: MTone.neutral),
                  const SizedBox(width: 10),
                  Expanded(child: Text('History', style: _cardHead)),
                ]),
                const SizedBox(height: 8),
                // A timeline: a dot per event, joined by a thin line.
                for (var i = 0; i < d.events.length; i++)
                  _historyRow(d.events.reversed.elementAt(i), last: i == d.events.length - 1),
              ],
            ),
          ),

        // M5 FE-3: only a saved task has a thread on the server.
        if (context.read<AppState>().isLiveTask(widget.task)) MCard(child: TaskComments(taskId: widget.task.id)),

        if (rejecting)
          MCard(
            highlight: const Color(0xFFE9B9AD),
            child: MTextField(
              controller: feedback,
              label: 'What needs redoing (required)',
              hint: 'Explain what needs to be redone…',
              lines: 3,
            ),
          ),

        if (_awaitingReview)
          Row(children: [
            const Icon(Icons.lock_clock_outlined, size: 16, color: MColors.muted),
            const SizedBox(width: 6),
            Expanded(
              child: Text('Your decision is saved to the activity log with the time.', style: MText.pill(color: MColors.muted)),
            ),
          ]),
      ],
    );
  }

  /// Approve / send back while it waits for review; edit / delete while it is
  /// still with the manager; nothing once it is closed.
  Widget? _bottomBar(TaskModel? d) {
    if (_awaitingReview && (!_live || d != null)) {
      return Row(children: [
        Expanded(
          flex: 2,
          child: MSecondaryButton(
            label: rejecting ? 'Back' : 'Needs redo',
            icon: rejecting ? Icons.close_rounded : Icons.replay_rounded,
            color: MColors.clay,
            onTap: () => setState(() => rejecting = !rejecting),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 3,
          child: MPrimaryButton(
            label: rejecting ? 'Send back' : 'Approve task',
            icon: rejecting ? Icons.send_rounded : Icons.check_rounded,
            color: rejecting ? MColors.clay : MColors.forest,
            loading: _saving,
            onTap: _saving ? null : (rejecting ? _confirmReject : _approve),
          ),
        ),
      ]);
    }
    if (_withManager) {
      final own = d?.source == 'landowner';
      return Row(children: [
        Expanded(
          flex: 2,
          child: MSecondaryButton(
            label: own ? 'Delete' : 'Cancel task',
            icon: own ? Icons.delete_outline_rounded : Icons.block_rounded,
            color: MColors.clay,
            onTap: _saving ? null : (own ? _delete : () => _cancel(context.read<AppState>())),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 3,
          child: MPrimaryButton(
            label: 'Edit task',
            icon: Icons.edit_rounded,
            loading: _saving,
            onTap: _saving ? null : _edit,
          ),
        ),
      ]);
    }
    return null;
  }

  Widget _historyRow(TaskEventModel e, {required bool last}) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 16,
            child: Column(children: [
              const SizedBox(height: 6),
              Container(
                width: 9,
                height: 9,
                decoration: const BoxDecoration(color: MColors.forest, shape: BoxShape.circle),
              ),
              if (!last) Expanded(child: Container(width: 2, color: MColors.track)),
            ]),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_eventLabel(e), style: MText.body(weight: FontWeight.w500).copyWith(fontSize: 14)),
                  Text(_when(e.createdAt), style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _when(DateTime? at) => at == null
      ? '—'
      : '${at.day}/${at.month} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

  static String _eventLabel(TaskEventModel e) {
    final what = switch (e.action) {
      'created' => 'Task created',
      'edited' => 'Task edited',
      'status_changed' => switch (e.toStatus) {
          'in_progress' => 'Work started',
          'done' => 'Marked done',
          'cancelled' => 'Cancelled',
          final s => 'Status: ${s ?? '—'}',
        },
      'submitted' => 'Submitted for your review',
      'approved' => 'Approved',
      'rejected' => 'Sent back',
      'proof_added' => 'Photo added',
      'proof_removed' => 'Photo removed',
      'subtask_completed' => 'Job done',
      'subtask_reopened' => 'Job reopened',
      'subtask_assigned' => 'Job given to a worker',
      'subtask_removed' => 'Job removed',
      'escalated' => 'Escalated — overdue',
      // A satellite task's patch, scanned with the disease model (SRS M3 FE-3).
      'zone_scanned' => 'Zone scanned',
      final a => a,
    };
    final note = (e.note ?? '').trim();
    return note.isEmpty ? what : '$what — $note';
  }

  Widget _photo(Color color, String caption, {required bool mirrored}) {
    return AspectRatio(
      aspectRatio: 1,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: color, borderRadius: MShape.r(MShape.field)),
        child: CustomPaint(
          painter: _HatchPainter(mirrored: mirrored),
          child: Container(
            alignment: Alignment.bottomLeft,
            padding: const EdgeInsets.all(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: const Color(0xB314241A), borderRadius: MShape.r(999)),
              child: Text(caption.isEmpty ? '—' : caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MText.pill(color: Colors.white, weight: FontWeight.w400).copyWith(fontSize: 10)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Change a task that is still with the manager. Only what changed is sent; the
/// server tells the manager their instructions moved.
class _EditTaskSheet extends StatefulWidget {
  final TaskItem task;
  final TaskModel detail;
  const _EditTaskSheet({required this.task, required this.detail});
  @override
  State<_EditTaskSheet> createState() => _EditTaskSheetState();
}

class _EditTaskSheetState extends State<_EditTaskSheet> {
  late final title = TextEditingController(text: widget.detail.title);
  late final instructions = TextEditingController(text: widget.detail.instructions ?? '');
  late final criteria = TextEditingController(text: widget.detail.successCriteria ?? '');
  late Priority priority = Priority.values.firstWhere(
      (p) => p.name == widget.detail.priority, orElse: () => Priority.medium);
  late DateTime? due = widget.detail.dueAt;
  bool saving = false;

  @override
  void dispose() {
    title.dispose();
    instructions.dispose();
    criteria.dispose();
    super.dispose();
  }

  String? _changed(TextEditingController c, String? was) =>
      c.text.trim() == (was ?? '').trim() ? null : c.text.trim();

  Future<void> _save() async {
    if (title.text.trim().isEmpty) {
      showToast(context, 'A task needs a title');
      return;
    }
    final d = widget.detail;
    setState(() => saving = true);
    try {
      await context.read<AppState>().editTask(
            widget.task,
            title: _changed(title, d.title),
            instructions: _changed(instructions, d.instructions),
            successCriteria: _changed(criteria, d.successCriteria),
            priority: priority.name == d.priority ? null : priority,
            dueAt: due == d.dueAt ? null : due,
          );
      if (mounted) Navigator.of(context).pop(true);
    } on AppException catch (e) {
      if (mounted) showToast(context, e.errorFor('title') ?? e.message);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        padding: const EdgeInsets.fromLTRB(MShape.gutter, 12, MShape.gutter, 20),
        decoration: const BoxDecoration(
          color: MColors.page,
          borderRadius: BorderRadius.vertical(top: Radius.circular(MShape.card)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(color: MColors.line, borderRadius: MShape.r(2)),
                  ),
                ),
                const SizedBox(height: 14),
                Row(children: [
                  const MIconBadge(Icons.edit_rounded, size: 40),
                  const SizedBox(width: 12),
                  Text('Edit task', style: MText.pageTitle()),
                ]),
                const SizedBox(height: 14),
                MCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MTextField(controller: title, label: 'Title'),
                      const SizedBox(height: 14),
                      MTextField(controller: instructions, label: 'Instructions', lines: 3),
                      const SizedBox(height: 14),
                      MTextField(controller: criteria, label: 'Success criteria', lines: 2),
                    ],
                  ),
                ),
                mGap,
                MCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const MFieldLabel('Priority'),
                      MSegmented<Priority>(
                        options: Priority.values,
                        value: priority,
                        label: (p) => p.label,
                        colorFor: (p) => p == Priority.high ? MColors.clay : null,
                        onChanged: (p) => setState(() => priority = p),
                      ),
                      const SizedBox(height: 14),
                      const MFieldLabel('Due date'),
                      MSecondaryButton(
                        label: due == null ? 'Set a due date' : 'Due ${due!.day}/${due!.month}/${due!.year}',
                        icon: Icons.event_outlined,
                        color: MColors.forest,
                        onTap: () async {
                          final now = DateTime.now();
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: due ?? now,
                            firstDate: now.subtract(const Duration(days: 1)),
                            lastDate: now.add(const Duration(days: 365)),
                          );
                          if (picked != null) setState(() => due = picked);
                        },
                      ),
                    ],
                  ),
                ),
                mGap,
                MPrimaryButton(
                  label: 'Save changes',
                  icon: Icons.check_rounded,
                  loading: saving,
                  onTap: saving ? null : _save,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// `repeating-linear-gradient(±45deg, rgba(233,225,205,.12) 0 1px, transparent
/// 1px 20px)` at .4 opacity — the faint weave over the proof photos.
class _HatchPainter extends CustomPainter {
  final bool mirrored;
  _HatchPainter({required this.mirrored});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFE9E1CD).withOpacity(.12 * .4)
      ..strokeWidth = 1;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate((mirrored ? -45 : 45) * math.pi / 180);
    final reach = size.width + size.height;
    for (var d = -reach; d < reach; d += 20) {
      canvas.drawLine(Offset(-reach, d), Offset(reach, d), paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HatchPainter old) => old.mirrored != mirrored;
}
