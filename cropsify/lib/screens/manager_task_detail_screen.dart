import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../data/models/task_model.dart';
import '../data/models/worker_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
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
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Give to a worker', style: MText.cardTitle()),
              Text(_detail?.parcelName ?? widget.task.parcel, style: MText.secondary()),
              const SizedBox(height: 12),
              if (workers.isEmpty)
                const MEmptyState(
                  icon: Icons.person_outline,
                  tone: MTone.slate,
                  message: 'No workers on this parcel yet. Add one from the Workers tab.',
                ),
              for (final w in workers) ...[
                Opacity(
                  opacity: w.userId != null ? 1 : .55,
                  child: MListRow(
                    leading: MAvatar(_initials(w.fullName), size: 36),
                    title: w.fullName,
                    subtitle: w.userId != null
                        ? (w.skill ?? 'Worker')
                        : 'Not signed up yet — ask them to register with ${w.phone ?? 'their number'}',
                    trailing: w.userId != null ? const Icon(Icons.chevron_right, color: MColors.muted) : null,
                    onTap: w.userId != null ? () => Navigator.of(sheetContext).pop(w) : null,
                  ),
                ),
                const SizedBox(height: 8),
              ],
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
          TextButton(
            style: TextButton.styleFrom(foregroundColor: MColors.clay),
            onPressed: () => Navigator.of(d).pop(true),
            child: const Text('Remove'),
          ),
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
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Choose a worker', style: MText.cardTitle()),
              const SizedBox(height: 12),
              for (final w in app.workers) ...[
                MListRow(
                  leading: MAvatar(w.initials, size: 36),
                  title: w.name,
                  subtitle: w.role,
                  trailing: Icon(
                    w.name == widget.task.worker ? Icons.radio_button_checked : Icons.radio_button_off,
                    color: w.name == widget.task.worker ? MColors.forest : MColors.line,
                  ),
                  onTap: () {
                    app.assignWorker(widget.task, w.name);
                    Navigator.of(sheetContext).pop();
                    showToast(context, '${w.name} assigned to this task');
                  },
                ),
                const SizedBox(height: 8),
              ],
              MSecondaryButton(label: 'Cancel', onTap: () => Navigator.of(sheetContext).pop()),
            ],
          ),
        ),
      ),
    );
  }

  /// Where the task stands on Assigned → In progress → Submitted → Approved.
  int get _stage {
    final s = _detail?.status;
    if (s != null) {
      return switch (s) {
        'approved' => 3,
        'pending_review' => 2,
        'assigned' => 0,
        _ => 1, // in progress, sent back
      };
    }
    return switch (widget.task.status) {
      TaskStatus.assigned => 0,
      TaskStatus.inProgress || TaskStatus.rejected => 1,
      TaskStatus.submitted || TaskStatus.pendingReview => 2,
      TaskStatus.approved || TaskStatus.done => 3,
    };
  }

  TextStyle get _cardHead => MText.body(weight: FontWeight.w600).copyWith(fontSize: 16);

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final t = widget.task;
    final done = t.subtasks.where((s) => s.done).length;
    final maps = t.details.isEmpty ? null : findMapsLink(t.details);
    final canScan = _live && _editable && _detail?.source == 'satellite' && _detail?.parcelId != null;
    final assignee = _live ? t.mgr : (t.worker.isEmpty ? 'Unassigned' : t.worker);

    return MPage(
      title: 'Task detail',
      bottom: _bottomBar(app),
      children: [
        _Timeline(stage: _stage),

        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(spacing: 6, runSpacing: 6, children: [
                MPill('From ${t.from}',
                    tone: MTone.brass, icon: t.from == 'Auto agent' ? Icons.auto_awesome : null),
                MPill(t.priority.label, tone: t.priority.tone),
              ]),
              const SizedBox(height: 12),
              Text(t.title, style: MText.cardTitle().copyWith(fontSize: 21, height: 1.3)),
              const SizedBox(height: 4),
              Text(t.due.isEmpty ? t.parcel : '${t.parcel} — due ${t.due}',
                  style: MText.secondary().copyWith(fontSize: 14)),
              const SizedBox(height: 12),
              const Divider(height: 1, color: MColors.skeleton),
              const SizedBox(height: 12),
              Row(
                children: [
                  MAvatar(assignee == 'Unassigned' ? '?' : _initials(assignee), size: 36),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // A real task is assigned to a manager, not a worker;
                        // only the landowner can reassign it.
                        Text('Assigned to', style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                        Text(assignee, style: MText.body(weight: FontWeight.w500)),
                      ],
                    ),
                  ),
                  if (!_live) MSecondaryButton(label: 'Assign', compact: true, onTap: _openAssign),
                ],
              ),
            ],
          ),
        ),

        if (t.details.isNotEmpty || canScan)
          MCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Instructions', style: _cardHead),
                if (t.details.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(t.details, style: MText.body(color: MColors.body).copyWith(fontSize: 14)),
                ],
                if (maps != null) ...[
                  const SizedBox(height: 12),
                  MSecondaryButton(
                    label: 'Open in Google Maps',
                    icon: Icons.place_outlined,
                    onTap: () => openMapsLink(context, maps),
                  ),
                ],
                // SRS M3 FE-3: at the stressed patch, the photo goes to the
                // disease model. The scan is filed on this task, and a confident
                // disease raises its own treatment task (ER27).
                if (canScan) ...[
                  const SizedBox(height: 8),
                  MSecondaryButton(
                    label: 'Scan this zone for disease',
                    icon: Icons.center_focus_weak,
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => CropScanScreen(parcelId: _detail!.parcelId, taskId: widget.task.id),
                    )),
                  ),
                ],
              ],
            ),
          ),

        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text('Subtasks', style: _cardHead)),
                  if (t.subtasks.isNotEmpty)
                    Text('$done of ${t.subtasks.length}',
                        style: MText.secondary(color: MColors.ink, weight: FontWeight.w600)),
                ],
              ),
              if (t.subtasks.isNotEmpty) ...[
                const SizedBox(height: 8),
                MProgressBar(done / t.subtasks.length),
                const SizedBox(height: 4),
              ],
              for (final s in t.subtasks)
                _SubtaskRow(
                  key: ObjectKey(s),
                  subtask: s,
                  onToggle: () => _run(() => app.toggleSubtask(t, s)),
                  onRemove: () => _run(() => app.removeSubtask(t, s)),
                  // Only a saved job on a task still in play can be handed out.
                  onAssign: _live && s.id != null && _editable ? () => _assignRow(s) : null,
                ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _newSubtask,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFF2F7F1),
                    foregroundColor: MColors.forest,
                    minimumSize: const Size(0, 48),
                  ),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text('Add subtask', style: MText.button(color: MColors.forest, size: 14)),
                ),
              ),
            ],
          ),
        ),

        // M5 FE-3: talk about the task with the landowner, on a saved task.
        if (_live) MCard(child: TaskComments(taskId: widget.task.id)),

        if (_live)
          ..._liveSections()
        else if (_hasProof)
          ..._sampleReviewSections(),
      ],
    );
  }

  /// The pinned action: submit for a real task still with the manager, approve
  /// or request changes on a sample worker job, nothing once it is out of hand.
  Widget? _bottomBar(AppState app) {
    final t = widget.task;
    if (_live) {
      if (_detail == null || !_editable) return null;
      return MPrimaryButton(
        label: _busy ? 'Sending…' : 'Submit for review',
        loading: _busy,
        onTap: _busy ? null : _submit,
      );
    }
    if (_hasProof) {
      return Row(
        children: [
          Expanded(
            child: MSecondaryButton(
              label: 'Request changes',
              color: MColors.clay,
              onTap: () {
                if (feedback.text.trim().isEmpty) {
                  showToast(context, 'Add feedback so the worker knows what to fix');
                  return;
                }
                // Sample task only — a real one never reaches this branch, so
                // this changes the phone and nothing else.
                app.rejectTask(t, reason: feedback.text);
                showToast(context, 'Changes requested — feedback sent to worker');
                Navigator.of(context).maybePop();
              },
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: MPrimaryButton(
              label: 'Approve work',
              onTap: () {
                app.markTaskDone(t);
                showToast(context, 'Approved — worker notified');
                Navigator.of(context).maybePop();
              },
            ),
          ),
        ],
      );
    }
    return MPrimaryButton(
      label: 'Submit for review',
      onTap: () {
        showToast(context, 'Task submitted to landowner for review');
        Navigator.of(context).maybePop();
      },
    );
  }

  /// What a manager can actually do with a real task: photograph the work,
  /// then send it to the landowner. Approving or rejecting is the landowner's
  /// decision and the server refuses it from anyone else.
  List<Widget> _liveSections() {
    final d = _detail;
    if (d == null) return [const MBanner('Loading the task…', icon: Icons.hourglass_empty)];

    Widget photosCard({required bool editable}) {
      final photos = d.attachmentCount;
      return MCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('Photo proof', style: _cardHead)),
                Text('$photos photo${photos == 1 ? '' : 's'}', style: MText.secondary()),
              ],
            ),
            if (editable) ...[
              const SizedBox(height: 12),
              _TakePhotoButton(busy: _busy, onTap: _busy ? null : _addProof),
              if (photos == 0) ...[
                const SizedBox(height: 8),
                Text('The landowner needs a photo before they can review this.', style: MText.secondary()),
              ],
            ],
            if (d.photos.isNotEmpty) ...[
              const SizedBox(height: 12),
              ProofPhotoStrip(photos: d.photos, onRemove: editable && !_busy ? _removeProof : null),
            ],
          ],
        ),
      );
    }

    switch (d.status) {
      case 'pending_review':
        return [
          const MBanner("Waiting for the landowner's review. Editing is paused.", icon: Icons.lock_outline),
          if (d.photos.isNotEmpty) photosCard(editable: false),
        ];
      case 'approved':
        return [
          const MBanner('Approved by the landowner. This task is closed.', kind: MBannerKind.success),
          if (d.photos.isNotEmpty) photosCard(editable: false),
        ];
      case 'cancelled':
        return [
          const MBanner('Cancelled by the landowner.', kind: MBannerKind.offline, icon: Icons.block),
          if (d.photos.isNotEmpty) photosCard(editable: false),
        ];
    }

    return [
      if (d.status == 'needs_redo' && (d.rejectionReason ?? '').isNotEmpty)
        MBanner('Sent back: "${d.rejectionReason}" You can edit again.',
            kind: MBannerKind.warning, icon: Icons.undo),
      photosCard(editable: true),
      MCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(TextSpan(
              text: 'Note for the landowner',
              style: _cardHead,
              children: [TextSpan(text: ' (optional)', style: MText.secondary())],
            )),
            const SizedBox(height: 10),
            TextField(
              controller: feedback,
              minLines: 3,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              style: MText.body(),
              decoration: const InputDecoration(hintText: 'What did you find?'),
            ),
          ],
        ),
      ),
    ];
  }

  /// Sample tasks only: reviewing a worker's job, which exists in the demo, not
  /// on the server.
  List<Widget> _sampleReviewSections() {
    final t = widget.task;
    return [
      MCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Worker photo proof', style: _cardHead),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _proofPhoto(const Color(0xFFCFE0CC), 'Before')),
                const SizedBox(width: 10),
                Expanded(child: _proofPhoto(const Color(0xFFDCE6C9), 'After')),
              ],
            ),
            const SizedBox(height: 10),
            MMeta(Icons.place_outlined,
                '${t.gps.isEmpty ? '30.19°N, 71.47°E' : t.gps} · ${t.when.isEmpty ? 'Today · 11:24 AM' : t.when}'),
          ],
        ),
      ),
      MCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Your feedback', style: _cardHead),
            const SizedBox(height: 10),
            TextField(
              controller: feedback,
              minLines: 3,
              maxLines: 5,
              style: MText.body(),
              decoration: const InputDecoration(hintText: 'Feedback for the worker…'),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _proofPhoto(Color color, String label) {
    return Container(
      height: 104,
      padding: const EdgeInsets.all(8),
      alignment: Alignment.bottomLeft,
      decoration: BoxDecoration(color: color, borderRadius: MShape.r(16)),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: const Color(0xB814241A), borderRadius: MShape.r(8)),
        child: Text(label, style: MText.pill(color: Colors.white, weight: FontWeight.w400)),
      ),
    );
  }
}

String _initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  return (parts.first[0] + (parts.length > 1 ? parts.last[0] : '')).toUpperCase();
}

/// Assigned → In progress → Submitted → Approved, with the steps done ticked
/// and the current one ringed.
class _Timeline extends StatelessWidget {
  final int stage;
  const _Timeline({required this.stage});

  static const _labels = ['Assigned', 'In progress', 'Submitted', 'Approved'];

  @override
  Widget build(BuildContext context) {
    return MCard(
      padding: const EdgeInsets.fromLTRB(10, 16, 10, 14),
      child: LayoutBuilder(builder: (context, c) {
        final col = c.maxWidth / 4;
        return Stack(
          children: [
            // The rail behind the dots, filled up to the current step.
            Positioned(top: 13, left: col / 2, right: col / 2, child: Container(height: 3, color: MColors.track)),
            Positioned(
                top: 13, left: col / 2, width: col * stage, child: Container(height: 3, color: MColors.barGood)),
            Row(
              children: [
                for (var i = 0; i < 4; i++)
                  Expanded(
                    child: Column(
                      children: [
                        _dot(i),
                        const SizedBox(height: 6),
                        Text(_labels[i],
                            textAlign: TextAlign.center,
                            style: MText.pill(
                              color: i == stage ? MColors.forest : (i < stage ? MColors.ink : MColors.muted),
                              weight: i == stage ? FontWeight.w600 : FontWeight.w400,
                            )),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        );
      }),
    );
  }

  Widget _dot(int i) {
    if (i < stage || (i == stage && stage == 3)) {
      return Container(
        width: 28,
        height: 28,
        decoration: const BoxDecoration(color: MColors.barGood, shape: BoxShape.circle),
        child: const Icon(Icons.check, size: 16, color: Colors.white),
      );
    }
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: i == stage ? MColors.barGood : const Color(0xFFC9D7CA), width: i == stage ? 3 : 2),
      ),
    );
  }
}

/// The big "Take photo" target.
class _TakePhotoButton extends StatelessWidget {
  final bool busy;
  final VoidCallback? onTap;
  const _TakePhotoButton({required this.busy, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFF2F7F1),
      shape: RoundedRectangleBorder(
        borderRadius: MShape.r(MShape.tile),
        side: const BorderSide(color: Color(0xFF9CC3A8), width: 2),
      ),
      child: InkWell(
        borderRadius: MShape.r(MShape.tile),
        onTap: onTap,
        child: SizedBox(
          height: 120,
          width: double.infinity,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (busy)
                const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5))
              else
                const Icon(Icons.photo_camera_outlined, size: 32, color: MColors.forest),
              const SizedBox(height: 8),
              Text(busy ? 'Uploading…' : 'Take photo', style: MText.button(color: MColors.forest, size: 16)),
            ],
          ),
        ),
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
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MTextField(controller: title, label: 'Heading', hint: 'e.g. Photograph 3 spots'),
            const SizedBox(height: 12),
            MTextField(controller: details, label: 'Details (optional)', lines: 2),
            const SizedBox(height: 12),
            // Who does it. The manager delegates; leaving it empty keeps the job
            // unassigned, to be given out later from its row.
            const MFieldLabel('Give to worker (optional)'),
            MChoiceChip(
              label: worker?.fullName ?? 'Choose a worker',
              selected: worker != null,
              // A long worker name must not push past the dialog's edge.
              shrinkLabel: true,
              icon: Icons.person_add_alt_outlined,
              onTap: () async {
                FocusScope.of(context).unfocus();
                final picked = await widget.pickWorker(context);
                if (picked != null && mounted) setState(() => worker = picked);
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: _add,
          style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
          child: const Text('Add'),
        ),
      ],
    );
  }
}

/// One subtask line: a checkbox, its heading and details, who has it, and a
/// remove button. A sample subtask's heading and details are editable in place.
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

  static const _bare = InputDecoration(
    isDense: true,
    filled: false,
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    contentPadding: EdgeInsets.zero,
  );

  @override
  Widget build(BuildContext context) {
    final s = widget.subtask;
    final saved = s.id != null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkResponse(
            onTap: widget.onToggle,
            radius: 22,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: s.done ? MColors.barGood : Colors.transparent,
                  border: Border.all(color: s.done ? MColors.barGood : const Color(0xFFC9D7CA), width: 2),
                  borderRadius: MShape.r(8),
                ),
                child: s.done ? const Icon(Icons.check, size: 16, color: Colors.white) : null,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: title,
                    // A saved subtask is the instruction someone is working to;
                    // editing it here would change the phone and not the record.
                    readOnly: saved,
                    onChanged: (v) => s.title = v,
                    style: MText.body(color: s.done ? MColors.muted : MColors.ink)
                        .copyWith(fontSize: 14, decoration: s.done ? TextDecoration.lineThrough : null),
                    decoration: _bare.copyWith(hintText: 'Subtask heading'),
                  ),
                  if (!saved || s.details.isNotEmpty)
                    TextField(
                      controller: details,
                      readOnly: saved,
                      onChanged: (v) => s.details = v,
                      maxLines: null,
                      style: MText.pill(color: MColors.muted, weight: FontWeight.w400),
                      decoration: _bare.copyWith(
                        contentPadding: const EdgeInsets.only(top: 2),
                        hintText: 'Details…',
                        hintStyle: MText.pill(color: MColors.muted, weight: FontWeight.w400),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (widget.onAssign != null || s.workerName != null)
            // Who the job is with; tap to give it to someone.
            s.workerName == null
                ? IconButton(
                    tooltip: 'Give to worker',
                    onPressed: widget.onAssign,
                    icon: const Icon(Icons.person_add_alt_outlined, size: 20, color: MColors.forest),
                  )
                : Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Tooltip(
                      message: s.workerName!,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: widget.onAssign,
                        child: MAvatar(_initials(s.workerName!), size: 28),
                      ),
                    ),
                  ),
          IconButton(
            tooltip: 'Remove',
            onPressed: widget.onRemove,
            icon: const Icon(Icons.close, size: 16, color: MColors.muted),
          ),
        ],
      ),
    );
  }
}
