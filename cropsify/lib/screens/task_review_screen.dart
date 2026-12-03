import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/task_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/task_comments.dart';
import '../widgets/maps_link.dart';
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

  static Color _statusColor(String s) => switch (s) {
        'pending_review' => AppColors.amber,
        'approved' => AppColors.moss,
        'needs_redo' || 'cancelled' => AppColors.clay,
        _ => AppColors.slate,
      };

  @override
  Widget build(BuildContext context) {
    final t = widget.task;
    final d = _detail;
    final status = _status;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
              child: Row(children: [
                BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                const SizedBox(width: 14),
                Text(_awaitingReview ? 'Review task' : 'Task', style: AppText.serif(size: 22)),
              ]),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _live ? _load : () async {},
                color: AppColors.forest,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 20),
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line))),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text((status == null ? t.status.label : _statusLabel(status)).toUpperCase(),
                              style: AppText.kicker(
                                  color: status == null ? t.status.color : _statusColor(status),
                                  size: 8.5,
                                  letterSpacing: .18)),
                          const SizedBox(height: 9),
                          Text(d?.title ?? t.title, style: AppText.serif(size: 26, height: 1.18)),
                          const SizedBox(height: 8),
                          Kicker('${t.parcel} — ${t.mgr}', size: 10.5, track: .13),
                        ],
                      ),
                    ),
                    if (_live && d == null)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 40),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    if (status == 'needs_redo' && (d?.rejectionReason ?? '').isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text('You sent it back: ${d!.rejectionReason}',
                          style: AppText.sans(size: 12.5, color: AppColors.clay, weight: FontWeight.w500, height: 1.5)),
                    ],
                    const SizedBox(height: 18),
                    const Kicker('Photo proof', size: 9, track: .2),
                    const SizedBox(height: 10),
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
                      Text('${d.photos.length} photo${d.photos.length == 1 ? '' : 's'} · tap one to see it full size',
                          style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                    ] else if (d != null)
                      Text('No photos yet. The manager adds them before submitting.',
                          style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400)),
                    // The criteria the landowner actually set. This used to be one
                    // invented sentence shown on every task — the reviewer's whole
                    // basis for approving or rejecting somebody's day of work, made
                    // up. When none was set, say so: an empty standard is a reason
                    // to look at the photos, not a reason to be told a fake one.
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      margin: const EdgeInsets.only(top: 16),
                      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line), bottom: BorderSide(color: AppColors.line))),
                      child: (d?.successCriteria ?? t.successCriteria).isEmpty
                          ? Text(
                              'No success criteria were set for this task. Judge it on '
                              'the instructions and the proof above.',
                              style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.6),
                            )
                          : Text.rich(TextSpan(
                              style: AppText.sans(size: 12.5, color: AppColors.moss, weight: FontWeight.w400, height: 1.6),
                              children: [
                                const TextSpan(text: 'Success criteria — ', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink)),
                                TextSpan(text: d?.successCriteria ?? t.successCriteria),
                              ],
                            )),
                    ),
                    if ((d?.instructions ?? t.details).isNotEmpty) ...[
                      const SizedBox(height: 14),
                      const Kicker('Instructions given', size: 9, track: .2),
                      const SizedBox(height: 8),
                      Text(d?.instructions ?? t.details,
                          style: AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.6)),
                      if (findMapsLink(d?.instructions ?? t.details) case final maps?) ...[
                        const SizedBox(height: 12),
                        OutlineActionButton(
                          label: 'Open in Google Maps',
                          height: 46,
                          icon: Icons.map_outlined,
                          color: AppColors.forest,
                          borderColor: const Color(0xFFCFC7B6),
                          onTap: () => openMapsLink(context, maps),
                        ),
                      ],
                    ],
                    if (d != null && d.subtasks.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      Kicker('Jobs · ${d.subtasks.where((s) => s.isDone).length} of ${d.subtasks.length} done',
                          size: 9, track: .2),
                      const SizedBox(height: 6),
                      for (final s in d.subtasks)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          child: Row(
                            children: [
                              Icon(s.isDone ? Icons.check_circle : Icons.radio_button_unchecked,
                                  size: 17, color: s.isDone ? AppColors.forest : AppColors.faint),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(s.title,
                                    style: AppText.sans(size: 13, weight: FontWeight.w500)),
                              ),
                              Text(s.assignedWorkerName ?? 'Unassigned',
                                  style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                            ],
                          ),
                        ),
                    ],
                    if (d != null && d.events.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      const Kicker('History', size: 9, track: .2),
                      const SizedBox(height: 6),
                      for (final e in d.events.reversed)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            '${_when(e.createdAt)}  ·  ${_eventLabel(e)}',
                            style: AppText.sans(size: 11.5, color: AppColors.body, weight: FontWeight.w400, height: 1.4),
                          ),
                        ),
                    ],
                    // M5 FE-3: only a saved task has a thread on the server.
                    if (context.read<AppState>().isLiveTask(widget.task)) ...[
                      const SizedBox(height: 24),
                      TaskComments(taskId: widget.task.id),
                    ],
                    if (rejecting) ...[
                      const SizedBox(height: 18),
                      const Kicker('What needs redoing (required)', color: AppColors.clay, size: 9.5, track: .2),
                      const SizedBox(height: 8),
                      Container(
                        decoration: BoxDecoration(border: Border.all(color: const Color(0xFFE4CFC8)), borderRadius: context.corners.br, color: AppColors.card),
                        height: 88,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        child: TextField(
                          controller: feedback,
                          maxLines: null,
                          expands: true,
                          textAlignVertical: TextAlignVertical.top,
                          style: AppText.sans(size: 14, weight: FontWeight.w400),
                          decoration: InputDecoration(border: InputBorder.none, hintText: 'Explain what needs to be redone…', hintStyle: AppText.sans(size: 14, color: AppColors.faint, weight: FontWeight.w400)),
                        ),
                      ),
                    ],
                    if (_awaitingReview) ...[
                      const SizedBox(height: 16),
                      Text('This decision is written to the immutable activity log with a timestamp.',
                          style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.55)),
                    ],
                  ],
                ),
              ),
            ),
            if (_awaitingReview && (!_live || d != null))
              _bar(
                OutlineActionButton(
                  label: rejecting ? 'Back' : 'Needs redo',
                  height: 56,
                  fontSize: 10,
                  track: .2,
                  color: AppColors.clay,
                  borderColor: const Color(0xFFE4CFC8),
                  onTap: () => setState(() => rejecting = !rejecting),
                ),
                PrimaryButton(
                  label: rejecting ? 'Send back' : 'Approve task',
                  height: 56,
                  fontSize: 10,
                  track: .2,
                  background: rejecting ? AppColors.clay : AppColors.forest,
                  onTap: _saving ? null : (rejecting ? _confirmReject : _approve),
                ),
              )
            else if (_withManager)
              _bar(
                OutlineActionButton(
                  label: d?.source == 'landowner' ? 'Delete' : 'Cancel task',
                  height: 56,
                  fontSize: 10,
                  track: .2,
                  color: AppColors.clay,
                  borderColor: const Color(0xFFE4CFC8),
                  onTap: _saving
                      ? null
                      : (d?.source == 'landowner' ? _delete : () => _cancel(context.read<AppState>())),
                ),
                PrimaryButton(
                  label: 'Edit task',
                  height: 56,
                  fontSize: 10,
                  track: .2,
                  onTap: _saving ? null : _edit,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _bar(Widget left, Widget right) => Container(
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
        // `flex:1` against `flex:1.5` in the mock.
        child: Row(children: [
          Expanded(flex: 2, child: left),
          const SizedBox(width: 10),
          Expanded(flex: 3, child: right),
        ]),
      );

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
        decoration: BoxDecoration(color: color, borderRadius: context.corners.br),
        child: CustomPaint(
          painter: _HatchPainter(mirrored: mirrored),
          child: Container(
            alignment: Alignment.bottomLeft,
            padding: const EdgeInsets.all(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                  borderRadius: context.corners.brSmall,
                  border: Border.all(color: const Color(0xFFEDE7D6).withOpacity(.4))),
              child: Text(caption.isEmpty ? '—' : caption,
                  style: AppText.sans(
                      size: 8, color: const Color(0xFFEDE7D6), weight: FontWeight.w400, letterSpacing: .4)),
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
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
        decoration: const BoxDecoration(color: AppColors.linen),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Edit task', style: AppText.serif(size: 24)),
              const SizedBox(height: 12),
              TextField(controller: title, decoration: const InputDecoration(labelText: 'Title')),
              TextField(
                  controller: instructions,
                  maxLines: null,
                  decoration: const InputDecoration(labelText: 'Instructions')),
              TextField(
                  controller: criteria,
                  maxLines: null,
                  decoration: const InputDecoration(labelText: 'Success criteria')),
              const SizedBox(height: 14),
              Row(
                children: [
                  for (final p in Priority.values) ...[
                    ChoiceChip(
                      label: Text(p.label),
                      selected: priority == p,
                      onSelected: (_) => setState(() => priority = p),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                icon: const Icon(Icons.event_outlined, size: 18),
                label: Text(due == null
                    ? 'Set a due date'
                    : 'Due ${due!.day}/${due!.month}/${due!.year}'),
                onPressed: () async {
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
              const SizedBox(height: 12),
              PrimaryButton(label: saving ? 'Saving…' : 'Save changes', height: 52, onTap: saving ? null : _save),
            ],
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
