import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../l10n/l10n.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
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

    TextStyle display(double size) =>
        rtl ? AppText.urdu(size: size, height: 2.1) : AppText.serif(size: size, height: 1.2);
    TextStyle body(double size, Color color) => rtl
        ? AppText.urdu(size: size, color: color, height: 2.1)
        : AppText.sans(size: size, color: color, weight: FontWeight.w400, height: 1.2);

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
                Expanded(child: Text(l.tasksMyTasks, style: display(22))),
              ]),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 20),
                children: [
                  Row(
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: task.priority.color),
                      ),
                      const SizedBox(width: 10),
                      Icon(taskStatusIcon(task.status), size: 14, color: task.status.color),
                      const SizedBox(width: 6),
                      Text(
                          rtl
                              ? taskStatusLabel(l, task.status)
                              : taskStatusLabel(l, task.status).toUpperCase(),
                          style: rtl
                              ? AppText.urdu(size: 11, color: task.status.color, height: 1.4)
                              : AppText.kicker(color: task.status.color, size: 8.5, letterSpacing: .16)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: EdgeInsets.only(top: rtl ? 16 : 6),
                        child: Icon(taskTypeIcon('${task.titleEn} ${task.titleUr}'),
                            size: 24, color: AppColors.brassDeep),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: Text(title, style: display(28))),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(parcel,
                      style: rtl
                          ? AppText.urdu(size: 10.5, color: AppColors.faint, height: 2)
                          : AppText.sans(
                              size: 10.5,
                              color: AppColors.faint,
                              weight: FontWeight.w400,
                              letterSpacing: 10.5 * .06)),
                  const SizedBox(height: 22),
                  Container(
                    padding: const EdgeInsets.only(bottom: 12),
                    decoration:
                        const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.ink))),
                    child: Text(l.jobInstructions, style: display(19)),
                  ),
                  if (working) ...[
                    const SizedBox(height: 10),
                    Text(l.jobStepsProgress(task.stepsDone.clamp(0, steps.length), steps.length),
                        style: body(12, AppColors.muted)),
                  ],
                  const SizedBox(height: 12),
                  for (final (i, step) in steps.indexed)
                    _Step(
                      number: i + 1,
                      text: step,
                      style: body(14, const Color(0xFF3A463D)),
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
                      labelStyle: body(11.5, AppColors.muted),
                      onDone: () => _tickStep(context, l, i + 1),
                    ),
                  // The final step: the photo of the finished work (FR5.20).
                  if (working) ...[
                    const SizedBox(height: 18),
                    _JobPhoto(task: task, rtl: rtl, body: body),
                  ],
                  if (directions != null) ...[
                    const SizedBox(height: 12),
                    OutlineActionButton(
                      label: l.jobGetDirections,
                      icon: Icons.directions_outlined,
                      height: 48,
                      onTap: () => openMapsLink(context, directions),
                    ),
                  ],

                  // In progress — the mock swaps the action row for a dashed
                  // capture well; the submit button lives in the footer.
                  if (task.status == TaskStatus.inProgress) ...[
                    const SizedBox(height: 22),
                    CustomPaint(
                      painter: const _DashedBorder(color: Color(0xFFC7BFAC)),
                      child: Container(
                        width: double.infinity,
                        color: AppColors.card,
                        padding: const EdgeInsets.all(26),
                        child: Column(
                          children: [
                            const Icon(Icons.photo_camera_outlined, size: 30, color: AppColors.brass),
                            const SizedBox(height: 12),
                            Text(l.jobAddPhoto,
                                textAlign: TextAlign.center, style: body(13, AppColors.muted)),
                            const SizedBox(height: 8),
                            Text(
                              l.jobGpsTimeStampedAutomatically,
                              textAlign: TextAlign.center,
                              style: rtl
                                  ? AppText.urdu(size: 9, color: const Color(0xFFB0A891), height: 1.4)
                                  : AppText.kicker(
                                      color: const Color(0xFFB0A891), size: 9, letterSpacing: .14),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  if (task.status == TaskStatus.submitted) ...[
                    const SizedBox(height: 22),
                    _Banner(
                      bg: const Color(0xFFF6EFDD),
                      border: const Color(0xFFE6D6AE),
                      icon: Icons.schedule,
                      iconColor: AppColors.amber,
                      text: l.jobProofSubmittedWaitingReview,
                      style: body(13, const Color(0xFF7A5A1A)),
                    ),
                  ],

                  if (task.live && task.status == TaskStatus.done) ...[
                    const SizedBox(height: 22),
                    _Banner(
                      bg: const Color(0xFFF6EFDD),
                      border: const Color(0xFFE6D6AE),
                      icon: Icons.check,
                      iconColor: AppColors.amber,
                      text: l.jobMarkedDoneManagerCheck,
                      style: body(13, const Color(0xFF7A5A1A)),
                    ),
                  ],

                  if (task.status == TaskStatus.approved) ...[
                    const SizedBox(height: 22),
                    _Banner(
                      bg: const Color(0xFFE9F0E7),
                      border: const Color(0xFFC6DBC2),
                      icon: Icons.check,
                      iconColor: AppColors.moss,
                      text: l.jobApprovedLandowner,
                      style: body(13, const Color(0xFF2F4A38)),
                    ),
                  ],

                  if (hasFeedback) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                          color: AppColors.card, border: Border.all(color: AppColors.line)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.chat_bubble_outline, size: 15, color: AppColors.brass),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${l.jobManagerFeedback} · ${task.fbBy}'
                                      .toUpperCase(),
                                  style: rtl
                                      ? AppText.urdu(size: 9, color: AppColors.brassDeep, height: 1.4)
                                      : AppText.kicker(
                                          color: AppColors.brassDeep, size: 8.5, letterSpacing: .16),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(rtl ? (task.fbUr ?? '') : (task.fbEn ?? ''),
                              style: body(14, const Color(0xFF3A463D))),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
              decoration:
                  const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
              child: task.live
                  ? _liveFooter(context, l)
                  : switch (task.status) {
                TaskStatus.assigned => PrimaryButton(
                    label: l.jobStartTask,
                    height: 56,
                    fontSize: 11,
                    track: .14,
                    onTap: () => context.read<AppState>().startWorkerTask(task),
                  ),
                TaskStatus.inProgress => PrimaryButton(
                    label: l.jobSubmitPhotoProof,
                    height: 56,
                    fontSize: 11,
                    track: .14,
                    onTap: () {
                      context.read<AppState>().submitWorkerTask(task);
                      Navigator.of(context).maybePop();
                    },
                  ),
                _ => OutlineActionButton(
                    label: '‹',
                    height: 56,
                    color: AppColors.muted,
                    borderColor: AppColors.hair,
                    fontSize: 11,
                    track: .14,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
              },
            ),
          ],
        ),
      ),
    );
  }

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
    if (task.status == TaskStatus.approved) {
      return OutlineActionButton(
        label: '‹',
        height: 56,
        color: AppColors.muted,
        borderColor: AppColors.hair,
        fontSize: 11,
        track: .14,
        onTap: () => Navigator.of(context).maybePop(),
      );
    }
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
        ? OutlineActionButton(
            label: l.jobNotDoneYet,
            height: 56,
            color: AppColors.muted,
            borderColor: AppColors.hair,
            fontSize: 11,
            track: .14,
            onTap: toggle,
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!task.readyToComplete) ...[
                Text(l.jobCompleteHint,
                    textAlign: TextAlign.center,
                    style: l.isUrdu
                        ? AppText.urdu(size: 12, color: AppColors.muted, height: 1.8)
                        : AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
                const SizedBox(height: 8),
              ],
              Opacity(
                opacity: task.readyToComplete ? 1 : .45,
                child: PrimaryButton(
                  label: l.jobMarkDone,
                  height: 56,
                  fontSize: 11,
                  track: .14,
                  onTap: task.readyToComplete ? toggle : null,
                ),
              ),
            ],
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
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.card, border: Border.all(color: AppColors.line)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (local != null && File(local).existsSync())
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: Image.file(File(local), height: 160, width: double.infinity, fit: BoxFit.cover),
              ),
            const SizedBox(height: 10),
            Row(children: [
              Icon(queued ? Icons.schedule : Icons.check_circle, size: 18,
                  color: queued ? AppColors.amber : AppColors.moss),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(queued ? l.jobPhotoQueued : l.jobPhotoSent,
                      style: widget.body(13, AppColors.ink))),
            ]),
            if (t.proofWithinParcel == false) ...[
              const SizedBox(height: 8),
              Text(l.jobPhotoOutside, style: widget.body(12, AppColors.clay)),
            ],
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: _busy ? null : _take,
                child: Text(l.jobRetakePhoto, style: widget.body(12, AppColors.forest)),
              ),
            ),
          ],
        ),
      );
    }

    return Opacity(
      opacity: unlocked ? 1 : .5,
      child: InkWell(
        onTap: unlocked && !_busy ? _take : null,
        child: CustomPaint(
          painter: const _DashedBorder(color: Color(0xFFC7BFAC)),
          child: Container(
            width: double.infinity,
            color: AppColors.card,
            padding: const EdgeInsets.all(26),
            child: Column(
              children: [
                if (_busy)
                  const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  Icon(unlocked ? Icons.photo_camera_outlined : Icons.lock_outline,
                      size: 30, color: AppColors.brass),
                const SizedBox(height: 12),
                Text(unlocked ? l.jobTakePhoto : l.jobPhotoAfterSteps,
                    textAlign: TextAlign.center, style: widget.body(13, AppColors.muted)),
                const SizedBox(height: 8),
                Text(
                  l.jobGpsTimeStampedAutomatically,
                  textAlign: TextAlign.center,
                  style: widget.rtl
                      ? AppText.urdu(size: 9, color: const Color(0xFFB0A891), height: 1.4)
                      : AppText.kicker(color: const Color(0xFFB0A891), size: 9, letterSpacing: .14),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Where a step stands (FR5.18): ticked, the one to do now, or waiting for the
/// one above it. `plain` is a sample job, which has no order to enforce.
enum _StepState { plain, done, current, locked }

/// One numbered step of the instruction, with its own listen button — and, on
/// a real job, its tick: only the current step can be ticked.
class _Step extends StatelessWidget {
  final int number;
  final String text;
  final TextStyle style;
  final _StepState state;
  final String doneLabel;
  final String lockedLabel;
  final TextStyle labelStyle;
  final VoidCallback onDone;
  const _Step({
    required this.number,
    required this.text,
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
    return Opacity(
      opacity: locked ? .45 : 1,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 24,
                  height: 24,
                  margin: const EdgeInsetsDirectional.only(end: 12, top: 2),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: state == _StepState.done ? AppColors.moss : AppColors.forest,
                  ),
                  child: switch (state) {
                    _StepState.done => const Icon(Icons.check, size: 14, color: AppColors.cream),
                    _StepState.locked => const Icon(Icons.lock_outline, size: 12, color: AppColors.cream),
                    _ => Text('$number',
                        style: AppText.sans(size: 11, color: AppColors.cream, weight: FontWeight.w600)),
                  },
                ),
                Expanded(child: Text(text, style: style)),
                const SizedBox(width: 10),
                ListenButton(key: ValueKey('listen-step-$number'), size: 34, text: () => text),
              ],
            ),
            if (state == _StepState.current) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 36),
                child: OutlineActionButton(
                  key: ValueKey('step-done-$number'),
                  label: doneLabel,
                  icon: Icons.check,
                  height: 42,
                  onTap: onDone,
                ),
              ),
            ],
            if (locked && lockedLabel.isNotEmpty) ...[
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 36),
                child: Text(lockedLabel, style: labelStyle),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  final Color bg;
  final Color border;
  final IconData icon;
  final Color iconColor;
  final String text;
  final TextStyle style;
  const _Banner({
    required this.bg,
    required this.border,
    required this.icon,
    required this.iconColor,
    required this.text,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: bg, border: Border.all(color: border)),
      child: Row(
        children: [
          Icon(icon, size: 18, color: iconColor),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: style)),
        ],
      ),
    );
  }
}

/// `border:1px dashed` has no Flutter equivalent, so the well's outline is
/// stroked by hand.
class _DashedBorder extends CustomPainter {
  final Color color;
  const _DashedBorder({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    const dash = 4.0, gap = 3.0;
    void run(Offset from, Offset to) {
      final total = (to - from).distance;
      final dir = (to - from) / total;
      var d = 0.0;
      while (d < total) {
        final end = (d + dash).clamp(0.0, total);
        canvas.drawLine(from + dir * d, from + dir * end, paint);
        d = end + gap;
      }
    }

    final r = Offset.zero & size;
    run(r.topLeft, r.topRight);
    run(r.topRight, r.bottomRight);
    run(r.bottomRight, r.bottomLeft);
    run(r.bottomLeft, r.topLeft);
  }

  @override
  bool shouldRepaint(_DashedBorder oldDelegate) => oldDelegate.color != color;
}
