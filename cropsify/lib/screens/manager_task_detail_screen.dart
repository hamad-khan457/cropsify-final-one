import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../data/models/task_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class ManagerTaskDetailScreen extends StatefulWidget {
  final TaskItem task;
  const ManagerTaskDetailScreen({super.key, required this.task});
  @override
  State<ManagerTaskDetailScreen> createState() => _ManagerTaskDetailScreenState();
}

class _ManagerTaskDetailScreenState extends State<ManagerTaskDetailScreen> {
  final feedback = TextEditingController();
  final _picker = ImagePicker();

  /// The full task from the server — subtasks, proof count, why it was sent
  /// back. Null for a sample task, and until it loads.
  TaskModel? _detail;
  bool _busy = false;

  late final bool _live = context.read<AppState>().isLiveTask(widget.task);

  @override
  void initState() {
    super.initState();
    if (_live) _loadDetail();
  }

  @override
  void dispose() {
    feedback.dispose();
    super.dispose();
  }

  Future<void> _loadDetail() async {
    try {
      final d = await context.read<AppState>().taskDetail(widget.task.id);
      if (!mounted) return;
      setState(() {
        _detail = d;
        widget.task.subtasks
          ..clear()
          ..addAll(d.subtasks.map((s) => s.toSubtask()));
      });
    } catch (e) {
      if (mounted) showToast(context, _messageOf(e));
    }
  }

  static String _messageOf(Object e) =>
      e is AppException ? e.message : 'Something went wrong. Check your connection and try again.';

  /// Run a server action, showing the server's own refusal if there is one.
  Future<bool> _run(Future<void> Function() action) async {
    try {
      await action();
      return true;
    } catch (e) {
      if (mounted) showToast(context, _messageOf(e));
      return false;
    }
  }

  // Sample tasks only: the worker-review step exists in the demo, not on the
  // server, where review is the landowner's alone.
  bool get _hasProof =>
      widget.task.status == TaskStatus.submitted || widget.task.status == TaskStatus.pendingReview;

  Future<void> _addProof() async {
    final XFile? file;
    try {
      file = await _picker.pickImage(source: ImageSource.camera, maxWidth: 1600, imageQuality: 85);
    } catch (e) {
      if (mounted) showToast(context, 'Could not open the camera. $e');
      return;
    }
    if (file == null || !mounted) return;
    final app = context.read<AppState>();
    setState(() => _busy = true);
    var queued = false;
    final ok = await _run(() async {
      final updated = await app.attachTaskProof(widget.task, file!.path);
      queued = updated == null;
      if (mounted && updated != null) setState(() => _detail = updated);
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      showToast(context, queued
          ? 'No signal — photo saved with its time and place, it uploads when you are back online'
          : 'Photo attached as proof');
    }
  }

  Future<void> _submit() async {
    final app = context.read<AppState>();
    setState(() => _busy = true);
    var queued = false;
    final ok = await _run(() async {
      queued = await app.submitTaskForReview(widget.task, note: feedback.text);
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      showToast(context, queued
          ? 'No signal — it will be sent for review when you are back online'
          : 'Submitted to the landowner for review');
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _newSubtask() async {
    final app = context.read<AppState>();
    if (!_live) {
      await app.addSubtask(widget.task, 'New subtask');
      if (mounted) showToast(context, 'New subtask added — type its heading & details');
      return;
    }
    final title = TextEditingController();
    final details = TextEditingController();
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('New subtask'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: title,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Heading')),
            TextField(
                controller: details,
                maxLines: null,
                decoration: const InputDecoration(labelText: 'Details (optional)')),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Add')),
        ],
      ),
    );
    final heading = title.text.trim();
    final more = details.text.trim();
    title.dispose();
    details.dispose();
    if (save != true || heading.isEmpty || !mounted) return;
    await _run(() => app.addSubtask(widget.task, heading, details: more));
  }

  void _openAssign() {
    final app = context.read<AppState>();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: const Color(0x8C101A14),
      builder: (sheetContext) => SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(26, 26, 26, 20),
          decoration: const BoxDecoration(color: AppColors.linen),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Assign task', style: AppText.serif(size: 24)),
              const SizedBox(height: 4),
              const Kicker('Choose a worker'),
              const SizedBox(height: 16),
              ...app.workers.map((w) => InkWell(
                    onTap: () {
                      app.assignWorker(widget.task, w.name);
                      Navigator.of(sheetContext).pop();
                      showToast(context, '${w.name} assigned to this task');
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      decoration:
                          const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                      child: Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                                shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                            child: Center(child: Text(w.initials, style: AppText.serif(size: 13))),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(w.name, style: AppText.sans(size: 13.5, weight: FontWeight.w600)),
                                const SizedBox(height: 2),
                                Text(w.role,
                                    style: AppText.sans(
                                        size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right, size: 15, color: Color(0xFFC3CBC4)),
                        ],
                      ),
                    ),
                  )),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: TextButton(
                  onPressed: () => Navigator.of(sheetContext).pop(),
                  child: Text('Cancel',
                      style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w500)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final t = widget.task;

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Task'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Row(
                    children: [
                      Text(t.priority.label.toUpperCase(),
                          style: AppText.kicker(color: t.priority.color, size: 8.5)),
                      const SizedBox(width: 10),
                      Container(width: 14, height: 1, color: AppColors.line2),
                      const SizedBox(width: 10),
                      Text('FROM ${t.from.toUpperCase()}', style: AppText.kicker(size: 8.5)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(t.title, style: AppText.serif(size: 27, height: 1.2)),
                  const SizedBox(height: 7),
                  Kicker('${t.parcel} — due ${t.due}', size: 10),
                  const SizedBox(height: 22),
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // A real task is assigned to a manager, not a
                              // worker; only the landowner can reassign it.
                              Kicker(_live ? 'Assigned to' : 'Assigned worker', size: 8.5),
                              const SizedBox(height: 6),
                              Text(_live ? t.mgr : (t.worker.isEmpty ? 'Unassigned' : t.worker),
                                  style: AppText.serif(size: 20)),
                            ],
                          ),
                        ),
                        if (!_live)
                        OutlinedButton(
                          onPressed: _openAssign,
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Color(0xFFCFC7B6)),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                          ),
                          child: Text('Assign', style: AppText.kicker(color: AppColors.forest, size: 9)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  const SectionHeaderRow(title: 'Subtasks'),
                  const SizedBox(height: 6),
                  ...t.subtasks.map((s) => _SubtaskRow(
                        key: ObjectKey(s),
                        subtask: s,
                        onToggle: () => _run(() => app.toggleSubtask(t, s)),
                        onRemove: () => _run(() => app.removeSubtask(t, s)),
                      )),
                  const SizedBox(height: 12),
                  OutlineActionButton(
                    label: 'Add subtask',
                    height: 50,
                    icon: Icons.add,
                    color: AppColors.forest,
                    borderColor: const Color(0xFFCFC7B6),
                    onTap: _newSubtask,
                  ),
                  if (_live)
                    ..._liveActions()
                  else if (_hasProof) ...[
                    const SizedBox(height: 26),
                    const SectionHeaderRow(title: 'Worker photo proof'),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(child: _proofPhoto(const Color(0xFF3A4E3E), 'BEFORE')),
                        const SizedBox(width: 8),
                        Expanded(child: _proofPhoto(const Color(0xFF44583C), 'AFTER')),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Icon(Icons.place_outlined, size: 13, color: AppColors.faint),
                        const SizedBox(width: 7),
                        Text(
                          '${t.gps.isEmpty ? '30.19°N, 71.47°E' : t.gps} · ${t.when.isEmpty ? 'Today · 11:24 AM' : t.when}',
                          style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400),
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    const SectionHeaderRow(title: 'Your feedback'),
                    const SizedBox(height: 12),
                    Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: const Color(0xFFCFC7B6)),
                        borderRadius: BorderRadius.circular(3),
                        color: AppColors.card,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                      child: TextField(
                        controller: feedback,
                        maxLines: 3,
                        style: AppText.sans(size: 14, weight: FontWeight.w400),
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          hintText: 'What was done well, or what needs fixing…',
                          hintStyle: AppText.sans(size: 14, color: AppColors.faint, weight: FontWeight.w400),
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        Expanded(
                          child: OutlineActionButton(
                            label: 'Request changes',
                            height: 54,
                            color: AppColors.clay,
                            borderColor: const Color(0xFFE4CFC8),
                            onTap: () {
                              if (feedback.text.trim().isEmpty) {
                                showToast(context, 'Add feedback so the worker knows what to fix');
                                return;
                              }
                              // Sample task only — a real one never reaches this
                              // branch, so this changes the phone and nothing else.
                              app.rejectTask(t, reason: feedback.text);
                              showToast(context, 'Changes requested — feedback sent to worker');
                              Navigator.of(context).maybePop();
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: PrimaryButton(
                            label: 'Approve work',
                            height: 54,
                            onTap: () {
                              app.markTaskDone(t);
                              showToast(context, 'Approved — worker notified');
                              Navigator.of(context).maybePop();
                            },
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    const SizedBox(height: 26),
                    PrimaryButton(
                      label: 'Submit for review',
                      height: 56,
                      onTap: () {
                        showToast(context, 'Task submitted to landowner for review');
                        Navigator.of(context).maybePop();
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// What a manager can actually do with a real task: photograph the work,
  /// then send it to the landowner. Approving or rejecting is the landowner's
  /// decision and the server refuses it from anyone else.
  List<Widget> _liveActions() {
    final d = _detail;

    Widget notice(IconData icon, String text) => Padding(
          padding: const EdgeInsets.only(top: 26),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 16, color: AppColors.muted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(text,
                    style: AppText.sans(
                        size: 13, color: AppColors.muted, weight: FontWeight.w400, height: 1.5)),
              ),
            ],
          ),
        );

    if (d == null) return [notice(Icons.hourglass_empty, 'Loading the task…')];
    switch (d.status) {
      case 'pending_review':
        return [notice(Icons.schedule, 'Submitted — waiting for the landowner’s review.')];
      case 'approved':
        return [notice(Icons.lock_outline, 'Approved by the landowner. This task is closed.')];
      case 'cancelled':
        return [notice(Icons.lock_outline, 'Cancelled by the landowner.')];
    }

    final photos = d.attachmentCount;
    return [
      if (d.status == 'needs_redo' && (d.rejectionReason ?? '').isNotEmpty)
        notice(Icons.reply, 'Sent back by the landowner: ${d.rejectionReason}'),
      const SizedBox(height: 26),
      const SectionHeaderRow(title: 'Photo proof'),
      const SizedBox(height: 10),
      Text(
        photos == 0
            ? 'No photo yet. The landowner needs one before they can review this.'
            : '$photos photo${photos == 1 ? '' : 's'} attached.',
        style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400),
      ),
      const SizedBox(height: 12),
      OutlineActionButton(
        label: 'Take photo',
        height: 50,
        icon: Icons.photo_camera_outlined,
        color: AppColors.forest,
        borderColor: const Color(0xFFCFC7B6),
        onTap: _busy ? null : _addProof,
      ),
      const SizedBox(height: 22),
      const SectionHeaderRow(title: 'Note for the landowner'),
      const SizedBox(height: 12),
      Container(
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFCFC7B6)),
          borderRadius: BorderRadius.circular(3),
          color: AppColors.card,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: TextField(
          controller: feedback,
          maxLines: 3,
          style: AppText.sans(size: 14, weight: FontWeight.w400),
          decoration: InputDecoration(
            border: InputBorder.none,
            hintText: 'What was done (optional)',
            hintStyle: AppText.sans(size: 14, color: AppColors.faint, weight: FontWeight.w400),
          ),
        ),
      ),
      const SizedBox(height: 22),
      PrimaryButton(
        label: _busy ? 'Sending…' : 'Submit for review',
        height: 56,
        onTap: _busy ? null : _submit,
      ),
    ];
  }

  Widget _proofPhoto(Color color, String label) {
    return AspectRatio(
      aspectRatio: 1,
      child: Stack(
        children: [
          Positioned.fill(child: Container(color: color)),
          Positioned(
            left: 8,
            bottom: 8,
            child: Text(label, style: AppText.kicker(color: AppColors.cream, size: 8)),
          ),
        ],
      ),
    );
  }
}

/// One subtask line: a checkbox, an editable heading, a remove button and a
/// free-text details field, all writing straight back into the task.
class _SubtaskRow extends StatefulWidget {
  final Subtask subtask;
  final VoidCallback onToggle;
  final VoidCallback onRemove;
  const _SubtaskRow({super.key, required this.subtask, required this.onToggle, required this.onRemove});
  @override
  State<_SubtaskRow> createState() => _SubtaskRowState();
}

class _SubtaskRowState extends State<_SubtaskRow> {
  late final title = TextEditingController(text: widget.subtask.title);
  late final details = TextEditingController(text: widget.subtask.details);

  @override
  void dispose() {
    title.dispose();
    details.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.subtask;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Column(
        children: [
          Row(
            children: [
              InkWell(
                onTap: widget.onToggle,
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: s.done ? AppColors.forest : Colors.transparent,
                    border: Border.all(color: s.done ? AppColors.forest : const Color(0xFFCFC7B6)),
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: s.done ? const Icon(Icons.check, size: 14, color: AppColors.cream) : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: title,
                  // A saved subtask is the instruction someone is working to;
                  // editing it here would change the phone and not the record.
                  readOnly: s.id != null,
                  onChanged: (v) => s.title = v,
                  style: AppText.sans(
                    size: 13.5,
                    weight: FontWeight.w600,
                    color: s.done ? AppColors.faint : AppColors.ink,
                  ).copyWith(decoration: s.done ? TextDecoration.lineThrough : null),
                  decoration: const InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    hintText: 'Subtask heading',
                  ),
                ),
              ),
              InkWell(
                onTap: widget.onRemove,
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(Icons.close, size: 15, color: AppColors.faint),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 32, top: 2),
            child: TextField(
              controller: details,
              readOnly: s.id != null,
              onChanged: (v) => s.details = v,
              maxLines: null,
              style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.5),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: 'Details…',
                hintStyle: AppText.sans(size: 11.5, color: AppColors.faint, weight: FontWeight.w400),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
