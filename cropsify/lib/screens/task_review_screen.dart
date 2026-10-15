import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class TaskReviewScreen extends StatefulWidget {
  final TaskItem task;
  const TaskReviewScreen({super.key, required this.task});
  @override
  State<TaskReviewScreen> createState() => _TaskReviewScreenState();
}

class _TaskReviewScreenState extends State<TaskReviewScreen> {
  bool rejecting = false;
  final feedback = TextEditingController();

  @override
  void dispose() {
    feedback.dispose();
    super.dispose();
  }

  bool _saving = false;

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
      showToast(context, 'Task rejected — manager notified');
      Navigator.of(context).pop();
    } on AppException catch (e) {
      if (!mounted) return;
      showToast(context, e.errorFor('reason') ?? e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.task;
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
                Text('Review task', style: AppText.serif(size: 22)),
              ]),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 20),
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line))),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t.status.label.toUpperCase(),
                            style: AppText.kicker(color: t.status.color, size: 8.5, letterSpacing: .18)),
                        const SizedBox(height: 9),
                        Text(t.title, style: AppText.serif(size: 26, height: 1.18)),
                        const SizedBox(height: 8),
                        Kicker('${t.parcel} — ${t.mgr}', size: 10.5, track: .13),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Kicker('Photo proof', size: 9, track: .2),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: _photo(const Color(0xFF3A4E3E), t.gps, mirrored: false)),
                      const SizedBox(width: 8),
                      Expanded(child: _photo(const Color(0xFF44583C), t.when, mirrored: true)),
                    ],
                  ),
                  // The criteria the landowner actually set. This used to be one
                  // invented sentence shown on every task — the reviewer's whole
                  // basis for approving or rejecting somebody's day of work, made
                  // up. When none was set, say so: an empty standard is a reason
                  // to look at the photos, not a reason to be told a fake one.
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    margin: const EdgeInsets.only(top: 16),
                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line), bottom: BorderSide(color: AppColors.line))),
                    child: t.successCriteria.isEmpty
                        ? Text(
                            'No success criteria were set for this task. Judge it on '
                            'the instructions and the proof above.',
                            style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.6),
                          )
                        : Text.rich(TextSpan(
                            style: AppText.sans(size: 12.5, color: AppColors.moss, weight: FontWeight.w400, height: 1.6),
                            children: [
                              const TextSpan(text: 'Success criteria — ', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink)),
                              TextSpan(text: t.successCriteria),
                            ],
                          )),
                  ),
                  if (t.details.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const Kicker('Instructions given', size: 9, track: .2),
                    const SizedBox(height: 8),
                    Text(t.details,
                        style: AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.6)),
                  ],
                  if (rejecting) ...[
                    const SizedBox(height: 18),
                    const Kicker('Rejection feedback (required)', color: AppColors.clay, size: 9.5, track: .2),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(border: Border.all(color: const Color(0xFFE4CFC8)), borderRadius: BorderRadius.circular(3), color: AppColors.card),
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
                  const SizedBox(height: 16),
                  Text('This decision is written to the immutable activity log with a timestamp.',
                      style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400, height: 1.55)),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
              child: Row(
                children: [
                  // `flex:1` against `flex:1.5` in the mock.
                  Expanded(
                    flex: 2,
                    child: OutlineActionButton(
                      label: 'Reject',
                      height: 56,
                      fontSize: 10,
                      track: .2,
                      color: AppColors.clay,
                      borderColor: const Color(0xFFE4CFC8),
                      onTap: () => setState(() => rejecting = true),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 3,
                    child: PrimaryButton(
                      label: rejecting ? 'Confirm rejection' : 'Approve task',
                      height: 56,
                      fontSize: 10,
                      track: .2,
                      background: rejecting ? AppColors.clay : AppColors.forest,
                      onTap: rejecting ? _confirmReject : _approve,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _photo(Color color, String caption, {required bool mirrored}) {
    return AspectRatio(
      aspectRatio: 1,
      child: Container(
        color: color,
        child: CustomPaint(
          painter: _HatchPainter(mirrored: mirrored),
          child: Container(
            alignment: Alignment.bottomLeft,
            padding: const EdgeInsets.all(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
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
