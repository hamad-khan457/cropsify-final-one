import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../data/models/task_model.dart';
import '../data/models/worker_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/task_comments.dart';
import '../widgets/maps_link.dart';
import '../widgets/proof_photos.dart';
import '../widgets/treatment_sheets.dart';
import 'crop_scan_screen.dart';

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
    final app = context.read<AppState>();
    // Fresh for the worker picker: someone who signed up since is now reachable.
    app.loadWorkers().catchError((Object _) {});
    try {
      final d = await app.taskDetail(widget.task.id);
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

  /// Still with the manager: once submitted, approved or cancelled, the jobs and
  /// photos are what the landowner judges, so they stop changing.
  bool get _editable =>
      !const ['pending_review', 'approved', 'cancelled'].contains(_detail?.status);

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
      if (!queued) await _askAboutTreatment();
      if (mounted) Navigator.of(context).maybePop();
    }
  }

  /// A task raised from a disease scan ends by filling in the scan's record
  /// (FR6.5): a treatment task asks what was applied, pre-filled with this task;
  /// the job's re-scan task asks how well the earlier treatment worked. Skipped
  /// once the record already has the answer, and always skippable.
  Future<void> _askAboutTreatment() async {
    final d = _detail;
    final scanId = d?.scanId;
    if (d == null || scanId == null || d.source != 'disease') return;
    final app = context.read<AppState>();
    try {
      final scan = await app.scanDetail(scanId);
      if (!mounted) return;
      final rescanOf = scan.treatments.where((t) => t.rescanTaskId == d.id).firstOrNull;
      if (rescanOf != null) {
        if (rescanOf.followUps.isNotEmpty) return;
        await showRateTreatmentSheet(context, treatment: rescanOf, disease: scan.disease);
        return;
      }
      if (scan.treatments.any((t) => t.taskId == d.id)) return;
      await showRecordTreatmentSheet(context, scanId: scanId, disease: scan.disease, taskId: d.id);
    } catch (e) {
      // The submission went through; the record can still be filled in from the
      // scan history, so this is a note, not a failure.
      if (mounted) showToast(context, 'Record the treatment from the disease history. ${_messageOf(e)}');
    }
  }

  Future<void> _newSubtask() async {
    final app = context.read<AppState>();
    if (!_live) {
      await app.addSubtask(widget.task, 'New subtask');
      if (mounted) showToast(context, 'New subtask added — type its heading & details');
      return;
    }
    // The dialog owns its text fields and disposes them itself, once its closing
    // animation is over. Disposing them here, the moment showDialog returns, tore
    // them down while the fading dialog still used them - the red
    // `_dependents.isEmpty` assertion on closing it.
    final job = await showDialog<_NewJob>(
      context: context,
      builder: (_) => _NewSubtaskDialog(pickWorker: _pickWorker),
    );
    if (job == null || !mounted) return;
    final worker = job.worker;
    if (await _run(() => app.addSubtask(widget.task, job.title,
            details: job.details, workerUserId: worker?.userId)) &&
        worker != null &&
        mounted) {
      showToast(context, '${worker.fullName} has been sent this job');
    }
  }

  /// The parcel's workers, to give a job to. One who has not signed up with the
  /// number they were registered under has no login to receive it, so is shown
  /// greyed out with the reason rather than left out.
  Future<WorkerModel?> _pickWorker(BuildContext from) {
    final app = context.read<AppState>();
    final parcelId = _detail?.parcelId;
    final workers = parcelId == null ? const <WorkerModel>[] : app.workersOnParcel(parcelId);
    return showModalBottomSheet<WorkerModel>(
      context: from,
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
              Text('Give to a worker', style: AppText.serif(size: 24)),
              const SizedBox(height: 4),
              Kicker(_detail?.parcelName ?? widget.task.parcel),
              const SizedBox(height: 12),
              if (workers.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text('No workers on this parcel yet. Add one from the Workers tab.',
                      style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400)),
                ),
              ...workers.map((w) {
                final reachable = w.userId != null;
                return InkWell(
                  onTap: reachable ? () => Navigator.of(sheetContext).pop(w) : null,
                  child: Opacity(
                    opacity: reachable ? 1 : .5,
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                      child: Row(
                        children: [
                          const Icon(Icons.person_outline, size: 20, color: AppColors.forest),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(w.fullName, style: AppText.sans(size: 13.5, weight: FontWeight.w600)),
                                const SizedBox(height: 2),
                                Text(
                                  reachable
                                      ? (w.skill ?? 'Worker')
                                      : 'Not signed up yet — ask them to register with ${w.phone ?? 'their number'}',
                                  style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400),
                                ),
                              ],
                            ),
                          ),
                          if (reachable) const Icon(Icons.chevron_right, size: 15, color: Color(0xFFC3CBC4)),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _assignRow(Subtask s) async {
    final worker = await _pickWorker(context);
    if (worker == null || !mounted) return;
    final app = context.read<AppState>();
    if (await _run(() => app.assignSubtaskWorker(s, worker)) && mounted) {
      showToast(context, '${worker.fullName} has been sent this job');
    }
  }

  Future<void> _removeProof(ProofPhoto p) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Remove this photo?'),
        content: const Text('It is taken off the task and deleted. You can take a new one.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.of(d).pop(true), child: const Text('Remove')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final app = context.read<AppState>();
    setState(() => _busy = true);
    await _run(() async {
      final updated = await app.removeTaskProof(widget.task, p.id);
      if (mounted) setState(() => _detail = updated);
    });
    if (mounted) setState(() => _busy = false);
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
                            shape: context.corners.border,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                          ),
                          child: Text('Assign', style: AppText.kicker(color: AppColors.forest, size: 9)),
                        ),
                      ],
                    ),
                  ),
                  if (t.details.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    const Kicker('Instructions', size: 9, track: .2),
                    const SizedBox(height: 8),
                    Text(t.details,
                        style: AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.6)),
                    if (findMapsLink(t.details) case final maps?) ...[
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
                  // SRS M3 FE-3: at the stressed patch, the photo goes to the
                  // disease model. The scan is filed on this task, and a confident
                  // disease raises its own treatment task (ER27).
                  if (_live && _editable && _detail?.source == 'satellite' && _detail?.parcelId != null) ...[
                    const SizedBox(height: 12),
                    OutlineActionButton(
                      label: 'Scan this zone for disease',
                      height: 46,
                      icon: Icons.document_scanner_outlined,
                      color: AppColors.forest,
                      borderColor: const Color(0xFFCFC7B6),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => CropScanScreen(parcelId: _detail!.parcelId, taskId: widget.task.id),
                      )),
                    ),
                  ],
                  const SizedBox(height: 24),
                  const SectionHeaderRow(title: 'Subtasks'),
                  const SizedBox(height: 6),
                  ...t.subtasks.map((s) => _SubtaskRow(
                        key: ObjectKey(s),
                        subtask: s,
                        onToggle: () => _run(() => app.toggleSubtask(t, s)),
                        onRemove: () => _run(() => app.removeSubtask(t, s)),
                        // Only a saved job on a task still in play can be handed out.
                        onAssign: _live && s.id != null && _editable ? () => _assignRow(s) : null,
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
                  // M5 FE-3: talk about the task with the landowner, on a saved task.
                  if (_live) ...[
                    const SizedBox(height: 26),
                    TaskComments(taskId: widget.task.id),
                  ],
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
                        borderRadius: context.corners.br,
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
    final frozen = <Widget>[
      if (d.photos.isNotEmpty) ...[
        const SizedBox(height: 22),
        const SectionHeaderRow(title: 'Photo proof'),
        const SizedBox(height: 12),
        ProofPhotoStrip(photos: d.photos),
      ],
    ];
    switch (d.status) {
      case 'pending_review':
        return [notice(Icons.schedule, 'Submitted — waiting for the landowner’s review.'), ...frozen];
      case 'approved':
        return [notice(Icons.lock_outline, 'Approved by the landowner. This task is closed.'), ...frozen];
      case 'cancelled':
        return [notice(Icons.lock_outline, 'Cancelled by the landowner.'), ...frozen];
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
            : '$photos photo${photos == 1 ? '' : 's'} attached. Tap one to see it; × removes it.',
        style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400),
      ),
      if (d.photos.isNotEmpty) ...[
        const SizedBox(height: 12),
        ProofPhotoStrip(photos: d.photos, onRemove: _busy ? null : _removeProof),
      ],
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
          borderRadius: context.corners.br,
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

/// What the new-subtask dialog hands back: the job, and who it goes to (if anyone).
class _NewJob {
  final String title;
  final String details;
  final WorkerModel? worker;
  const _NewJob(this.title, this.details, this.worker);
}

/// Heading, details and an optional worker for a new subtask. Its own widget so
/// the text controllers live and die with the dialog, not with the call that
/// opened it.
class _NewSubtaskDialog extends StatefulWidget {
  final Future<WorkerModel?> Function(BuildContext from) pickWorker;
  const _NewSubtaskDialog({required this.pickWorker});
  @override
  State<_NewSubtaskDialog> createState() => _NewSubtaskDialogState();
}

class _NewSubtaskDialogState extends State<_NewSubtaskDialog> {
  final title = TextEditingController();
  final details = TextEditingController();
  WorkerModel? worker;

  @override
  void dispose() {
    title.dispose();
    details.dispose();
    super.dispose();
  }

  void _add() {
    final heading = title.text.trim();
    if (heading.isEmpty) {
      showToast(context, 'Give the job a heading');
      return;
    }
    Navigator.of(context).pop(_NewJob(heading, details.text.trim(), worker));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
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
          const SizedBox(height: 14),
          // Who does it. The manager delegates; leaving it empty keeps the job
          // unassigned, to be given out later from its row.
          InkWell(
            onTap: () async {
              FocusScope.of(context).unfocus();
              final picked = await widget.pickWorker(context);
              if (picked != null && mounted) setState(() => worker = picked);
            },
            child: InputDecorator(
              decoration: const InputDecoration(labelText: 'Give to worker'),
              child: Row(
                children: [
                  Expanded(child: Text(worker?.fullName ?? 'Choose a worker (optional)')),
                  const Icon(Icons.person_add_alt_outlined, size: 18, color: AppColors.forest),
                ],
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        TextButton(onPressed: _add, child: const Text('Add')),
      ],
    );
  }
}

/// One subtask line: a checkbox, an editable heading, a remove button and a
/// free-text details field, all writing straight back into the task.
class _SubtaskRow extends StatefulWidget {
  final Subtask subtask;
  final VoidCallback onToggle;
  final VoidCallback onRemove;

  /// Hand the job to a worker. Null hides the button (sample or locked task).
  final VoidCallback? onAssign;
  const _SubtaskRow(
      {super.key, required this.subtask, required this.onToggle, required this.onRemove, this.onAssign});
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
                    borderRadius: context.corners.brSmall,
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
              if (widget.onAssign != null || s.workerName != null) ...[
                const SizedBox(width: 8),
                // Who the job is with, on the right, tappable to give it to someone.
                InkWell(
                  onTap: widget.onAssign,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      border: Border.all(color: s.workerName == null ? AppColors.forest : AppColors.line2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(s.workerName == null ? Icons.person_add_alt_outlined : Icons.person_outline,
                            size: 13, color: AppColors.forest),
                        const SizedBox(width: 4),
                        Text(s.workerName ?? 'Give to worker',
                            style: AppText.sans(size: 10.5, color: AppColors.forest, weight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ),
              ],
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
