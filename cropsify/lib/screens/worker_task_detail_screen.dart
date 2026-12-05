import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../l10n/l10n.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast, taskTypeIcon;
import '../widgets/manager_ui.dart';
import '../widgets/worker_ui.dart';
import '../widgets/listen_button.dart';
import '../widgets/maps_link.dart';

/// A job's instruction as the steps a worker follows, one per line or
/// sentence, so each can be read aloud on its own (FR5.19).
List<String> instructionSteps(String instructions) => instructions
    .split(RegExp(r'\n+'))
    .expand((para) => para.split(RegExp(r'(?<=[.!?۔])\s+')))
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty)
    .toList();

class WorkerTaskDetailScreen extends StatelessWidget {
  final WorkerTaskModel task;
  const WorkerTaskDetailScreen({super.key, required this.task});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final l = AppLocalizations.of(context);
    final rtl = app.lang == 'ur';
    final title = rtl ? task.titleUr : task.titleEn;
    final parcel = rtl ? task.parcelUr : task.parcelEn;
    final ins = rtl ? task.insUr : task.insEn;
    final hasFeedback = task.fbEn != null;
    // A real job's steps are the server's (FR5.18): it counts them to decide
    // when the job may be completed. Sample jobs split their own text.
    final steps = task.live && task.steps.isNotEmpty ? task.steps : instructionSteps(ins);
    // Steps unlock one by one only while a real job is still open.
    final working = task.live && task.status == TaskStatus.assigned;
    final directions = task.navigateUrl ?? findMapsLink(ins);
    final done = task.stepsDone.clamp(0, steps.length);

    TextStyle body(double size, Color color) => wStyle('$title$ins', MText.body(color: color).copyWith(fontSize: size));

    return Scaffold(
      backgroundColor: MColors.page,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(MShape.gutter, 8, MShape.gutter, 8),
              child: Row(children: [
                MIconButton(
                  icon: rtl ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded,
                  tooltip: l.tasksMyTasks,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.tasksMyTasks, style: wStyle(l.tasksMyTasks, MText.pill(color: MColors.muted, weight: FontWeight.w400))),
                    Text(title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: wStyle(title, MText.pageTitle().copyWith(fontSize: 19))),
                  ]),
                ),
                const SizedBox(width: 8),
                ListenPill(text: () => l.sentences([title, ...steps])),
              ]),
            ),
            Expanded(
              child: ListView(
                padding: mPagePadding,
                children: [
                  // What and where, and how it stands.
                  MCard(
                    child: Row(
                      children: [
                        MIconBadge(taskTypeIcon('${task.titleEn} ${task.titleUr}')),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (parcel.isNotEmpty)
                                Row(children: [
                                  const Icon(Icons.place_outlined, size: 16, color: MColors.muted),
                                  const SizedBox(width: 4),
                                  Flexible(child: Text(parcel, style: wStyle(parcel, MText.secondary()))),
                                ]),
                              const SizedBox(height: 6),
                              Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                                WStatusPill(task.status),
                                WPriority(task.priority),
                              ]),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  mGap,
                  // The instruction, step by step.
                  MCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          const MIconBadge(Icons.checklist_rounded, size: 38),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(l.jobInstructions,
                                style: wStyle(l.jobInstructions, MText.cardTitle(color: MColors.forest).copyWith(fontWeight: FontWeight.w700))),
                          ),
                        ]),
                        if (working) ...[
                          const SizedBox(height: 12),
                          Text(l.jobStepsProgress(done, steps.length),
                              style: wStyle(l.jobInstructions, MText.secondary(color: MColors.ink, weight: FontWeight.w600))),
                          const SizedBox(height: 6),
                          MProgressBar(steps.isEmpty ? 0 : done / steps.length),
                        ],
                        const SizedBox(height: 6),
                        for (final (i, step) in steps.indexed)
                          _Step(
                            number: i + 1,
                            text: step,
                            last: i == steps.length - 1,
                            style: wStyle(step, MText.body(color: MColors.body).copyWith(fontSize: 15)),
                            state: !task.live
                                ? _StepState.plain
                                : !working || i < task.stepsDone
                                    ? _StepState.done
                                    : i == task.stepsDone
                                        ? _StepState.current
                                        : _StepState.locked,
                            doneLabel: l.jobStepDone,
                            // Said once, under the first locked step, not under every one.
                            lockedLabel: i == task.stepsDone + 1 ? l.jobStepLocked : '',
                            labelStyle: wStyle(l.jobStepLocked, MText.secondary()),
                            onDone: () => _tickStep(context, l, i + 1),
                          ),
                      ],
                    ),
                  ),
                  // The final step: the photo of the finished work (FR5.20).
                  if (working) ...[
                    mGap,
                    _JobPhoto(task: task, rtl: rtl, body: body),
                  ],
                  if (directions != null) ...[
                    const SizedBox(height: 12),
                    MSecondaryButton(
                      label: l.jobGetDirections,
                      icon: Icons.directions_rounded,
                      color: MColors.forest,
                      onTap: () => openMapsLink(context, directions),
                    ),
                  ],

                  // A sample job in progress: the capture well; the submit
                  // button lives in the footer.
                  if (task.status == TaskStatus.inProgress) ...[
                    mGap,
                    _CaptureWell(
                      icon: Icons.photo_camera_outlined,
                      title: l.jobAddPhoto,
                      note: l.jobGpsTimeStampedAutomatically,
                    ),
                  ],

                  if (task.status == TaskStatus.submitted) ...[
                    mGap,
                    MBanner(l.jobProofSubmittedWaitingReview, kind: MBannerKind.warning, icon: Icons.schedule_rounded),
                  ],
                  if (task.live && task.status == TaskStatus.done) ...[
                    mGap,
                    MBanner(l.jobMarkedDoneManagerCheck, kind: MBannerKind.warning, icon: Icons.check_rounded),
                  ],
                  if (task.status == TaskStatus.approved) ...[
                    mGap,
                    MBanner(l.jobApprovedLandowner, kind: MBannerKind.success, icon: Icons.verified_rounded),
                  ],

                  if (hasFeedback) ...[
                    mGap,
                    MCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            const MIconBadge(Icons.chat_bubble_outline_rounded, size: 36),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text('${l.jobManagerFeedback} · ${task.fbBy}',
                                  style: wStyle(l.jobManagerFeedback, MText.body(color: MColors.forest, weight: FontWeight.w600))),
                            ),
                          ]),
                          const SizedBox(height: 10),
                          Text(rtl ? (task.fbUr ?? '') : (task.fbEn ?? ''),
                              style: wStyle(rtl ? (task.fbUr ?? '') : (task.fbEn ?? ''),
                                  MText.body(color: MColors.body).copyWith(fontSize: 15))),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            MPinnedBar(
              child: task.live
                  ? _liveFooter(context, l)
                  : switch (task.status) {
                      TaskStatus.assigned => MPrimaryButton(
                          label: l.jobStartTask,
                          icon: Icons.play_arrow_rounded,
                          onTap: () => context.read<AppState>().startWorkerTask(task),
                        ),
                      TaskStatus.inProgress => MPrimaryButton(
                          label: l.jobSubmitPhotoProof,
                          icon: Icons.upload_rounded,
                          onTap: () {
                            context.read<AppState>().submitWorkerTask(task);
                            Navigator.of(context).maybePop();
                          },
                        ),
                      _ => _backButton(context, rtl, l),
                    },
            ),
          ],
        ),
      ),
    );
  }

  /// Back to the list, once there is nothing left to do on the job.
  Widget _backButton(BuildContext context, bool rtl, AppLocalizations l) => MSecondaryButton(
        label: l.tasksMyTasks,
        icon: rtl ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded,
        color: MColors.forest,
        onTap: () => Navigator.of(context).maybePop(),
      );

  Future<void> _tickStep(BuildContext context, AppLocalizations l, int step) async {
    try {
      await context.read<AppState>().completeJobStep(task, step);
    } catch (e) {
      if (context.mounted) showToast(context, e is AppException ? e.message : l.jobCouldNotSaveTry);
    }
  }

  /// A real job: the worker reports it done — only once every step is ticked and
  /// the photo is on it (FR5.21; the server refuses otherwise) — or not done
  /// after all.
  Widget _liveFooter(BuildContext context, AppLocalizations l) {
    if (task.status == TaskStatus.approved) return _backButton(context, l.isUrdu, l);
    final done = task.status == TaskStatus.done;
    Future<void> toggle() async {
      try {
        await context.read<AppState>().setJobDone(task, !done);
      } catch (e) {
        if (context.mounted) {
          showToast(context, e is AppException ? e.message : l.jobCouldNotSaveTry);
        }
      }
    }

    return done
        ? MSecondaryButton(label: l.jobNotDoneYet, icon: Icons.undo_rounded, color: MColors.muted, onTap: toggle)
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!task.readyToComplete) ...[
                Text(l.jobCompleteHint, textAlign: TextAlign.center, style: wStyle(l.jobCompleteHint, MText.secondary())),
                const SizedBox(height: 8),
              ],
              MPrimaryButton(
                label: l.jobMarkDone,
                icon: Icons.check_rounded,
                onTap: task.readyToComplete ? toggle : null,
              ),
            ],
          );
  }
}

/// A rounded light-green well for a photo still to be taken: an icon, what to
/// do, and that it is stamped with place and time.
class _CaptureWell extends StatelessWidget {
  final IconData icon;
  final String title;
  final String note;
  final bool busy;
  const _CaptureWell({required this.icon, required this.title, required this.note, this.busy = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: MColors.leafWash,
        borderRadius: MShape.r(MShape.card),
        border: Border.all(color: MColors.forest.withOpacity(.35), width: 1.5),
      ),
      child: Column(
        children: [
          if (busy)
            const SizedBox(width: 30, height: 30, child: CircularProgressIndicator(strokeWidth: 2.4, color: MColors.forest))
          else
            Container(
              width: 56,
              height: 56,
              decoration: const BoxDecoration(color: MColors.card, shape: BoxShape.circle),
              child: Icon(icon, size: 28, color: MColors.forest),
            ),
          const SizedBox(height: 12),
          Text(title, textAlign: TextAlign.center, style: wStyle(title, MText.body(color: MColors.forest, weight: FontWeight.w600))),
          const SizedBox(height: 4),
          Text(note, textAlign: TextAlign.center, style: wStyle(note, MText.secondary())),
        ],
      ),
    );
  }
}

/// The photo of the finished job (FR5.20): locked until every step is ticked,
/// then the camera, with the phone's GPS fix sent alongside. Once taken it is
/// shown back, with a warning when it was taken off the parcel.
class _JobPhoto extends StatefulWidget {
  final WorkerTaskModel task;
  final bool rtl;
  final TextStyle Function(double size, Color color) body;
  const _JobPhoto({required this.task, required this.rtl, required this.body});

  @override
  State<_JobPhoto> createState() => _JobPhotoState();
}

class _JobPhotoState extends State<_JobPhoto> {
  final _picker = ImagePicker();
  bool _busy = false;

  Future<void> _take() async {
    final l = AppLocalizations.of(context);
    final XFile? file;
    try {
      // Compressed on the phone: a field connection should not carry 10 MB.
      file = await _picker.pickImage(source: ImageSource.camera, maxWidth: 1600, imageQuality: 70);
    } catch (_) {
      if (mounted) showToast(context, l.jobCameraFailed);
      return;
    }
    if (file == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final outcome = await context.read<AppState>().attachJobProof(widget.task, file.path);
      if (!mounted) return;
      switch (outcome) {
        case JobProofOutcome.noLocation:
          showToast(context, l.jobNeedsGps);
        case JobProofOutcome.queued:
          showToast(context, l.jobPhotoQueued);
        case JobProofOutcome.sent:
          break;
      }
    } on AppException catch (e) {
      if (mounted) showToast(context, e.errorFor('attachmentId') ?? e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final app = context.watch<AppState>();
    final t = widget.task;
    final unlocked = t.stepsDone >= t.steps.length;
    final local = t.proofLocalPath;

    if (t.hasProof) {
      final queued = app.jobProofQueued(t.id);
      final status = queued ? l.jobPhotoQueued : l.jobPhotoSent;
      return MCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (local != null && File(local).existsSync())
              ClipRRect(
                borderRadius: MShape.r(MShape.field),
                child: Image.file(File(local), height: 170, width: double.infinity, fit: BoxFit.cover),
              ),
            const SizedBox(height: 10),
            Row(children: [
              Icon(queued ? Icons.schedule_rounded : Icons.check_circle_rounded,
                  size: 20, color: queued ? MColors.amber : MColors.forest),
              const SizedBox(width: 8),
              Expanded(child: Text(status, style: wStyle(status, MText.body(weight: FontWeight.w600)))),
            ]),
            if (t.proofWithinParcel == false) ...[
              const SizedBox(height: 8),
              MBanner(l.jobPhotoOutside, kind: MBannerKind.warning, icon: Icons.wrong_location_outlined),
            ],
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                onPressed: _busy ? null : _take,
                icon: const Icon(Icons.photo_camera_outlined, size: 18, color: MColors.forest),
                label: Text(l.jobRetakePhoto,
                    style: wStyle(l.jobRetakePhoto, MText.secondary(color: MColors.forest, weight: FontWeight.w700))),
              ),
            ),
          ],
        ),
      );
    }

    return Opacity(
      opacity: unlocked ? 1 : .5,
      child: InkWell(
        borderRadius: MShape.r(MShape.card),
        onTap: unlocked && !_busy ? _take : null,
        child: _CaptureWell(
          icon: unlocked ? Icons.photo_camera_outlined : Icons.lock_outline_rounded,
          title: unlocked ? l.jobTakePhoto : l.jobPhotoAfterSteps,
          note: l.jobGpsTimeStampedAutomatically,
          busy: _busy,
        ),
      ),
    );
  }
}

/// Where a step stands (FR5.18): ticked, the one to do now, or waiting for the
/// one above it. `plain` is a sample job, which has no order to enforce.
enum _StepState { plain, done, current, locked }

/// One numbered step of the instruction, with its own 40 px listen button —
/// and, on a real job, its tick: only the current step can be ticked; later
/// ones are dimmed and locked.
class _Step extends StatelessWidget {
  final int number;
  final String text;
  final bool last;
  final TextStyle style;
  final _StepState state;
  final String doneLabel;
  final String lockedLabel;
  final TextStyle labelStyle;
  final VoidCallback onDone;
  const _Step({
    required this.number,
    required this.text,
    required this.last,
    required this.style,
    required this.state,
    required this.doneLabel,
    required this.lockedLabel,
    required this.labelStyle,
    required this.onDone,
  });

  @override
  Widget build(BuildContext context) {
    final locked = state == _StepState.locked;
    final current = state == _StepState.current;
    return Opacity(
      opacity: locked ? .45 : 1,
      child: Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: current ? MColors.leafWash : MColors.field,
          borderRadius: MShape.r(MShape.field),
          border: current ? Border.all(color: MColors.forest, width: 1.5) : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 28,
                  height: 28,
                  margin: const EdgeInsetsDirectional.only(end: 12, top: 4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: state == _StepState.done ? MColors.barGood : MColors.forest,
                  ),
                  child: switch (state) {
                    _StepState.done => const Icon(Icons.check_rounded, size: 16, color: Colors.white),
                    _StepState.locked => const Icon(Icons.lock_outline_rounded, size: 14, color: Colors.white),
                    _ => Text('$number', style: MText.pill(color: Colors.white, weight: FontWeight.w700)),
                  },
                ),
                Expanded(child: Text(text, style: style)),
                const SizedBox(width: 8),
                ListenButton(key: ValueKey('listen-step-$number'), size: 40, text: () => text),
              ],
            ),
            if (current) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 40),
                child: MPrimaryButton(
                  key: ValueKey('step-done-$number'),
                  label: doneLabel,
                  icon: Icons.check_rounded,
                  compact: true,
                  onTap: onDone,
                ),
              ),
            ],
            if (locked && lockedLabel.isNotEmpty) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 40),
                child: Text(lockedLabel, style: labelStyle),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
