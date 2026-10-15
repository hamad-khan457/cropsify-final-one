import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class WorkerTaskDetailScreen extends StatelessWidget {
  final WorkerTaskModel task;
  const WorkerTaskDetailScreen({super.key, required this.task});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final rtl = app.lang == 'ur';
    final title = rtl ? task.titleUr : task.titleEn;
    final parcel = rtl ? task.parcelUr : task.parcelEn;
    final ins = rtl ? task.insUr : task.insEn;
    final hasFeedback = task.fbEn != null;

    TextStyle display(double size) =>
        rtl ? AppText.urdu(size: size, height: 2.1) : AppText.serif(size: size, height: 1.2);
    TextStyle body(double size, Color color) => rtl
        ? AppText.urdu(size: size, color: color, height: 2.1)
        : AppText.sans(size: size, color: color, weight: FontWeight.w400, height: 1.2);

    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        backgroundColor: AppColors.paper,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
                child: Row(children: [
                  BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 14),
                  Expanded(child: Text(rtl ? 'میرے کام' : 'My Tasks', style: display(22))),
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
                        Text(task.status.label.toUpperCase(),
                            style: AppText.kicker(color: task.status.color, size: 8.5, letterSpacing: .16)),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(title, style: display(28)),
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
                      child: Text(rtl ? 'ہدایات' : 'Instructions', style: display(19)),
                    ),
                    const SizedBox(height: 12),
                    Text(ins, style: body(14, const Color(0xFF3A463D))),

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
                              Text(rtl ? 'تصویر شامل کریں' : 'Add photo',
                                  textAlign: TextAlign.center, style: body(13, AppColors.muted)),
                              const SizedBox(height: 8),
                              Text(
                                rtl
                                    ? 'جی پی ایس اور وقت خودکار درج'
                                    : 'GPS & TIME STAMPED AUTOMATICALLY',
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
                        text: rtl ? 'ثبوت بھیج دیا — جائزے کا انتظار' : 'Proof submitted — waiting for review',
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
                        text: rtl ? 'مکمل — مینیجر جانچ کرے گا' : 'Marked done — your manager will check it',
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
                        text: rtl ? 'مالک نے منظور کر لیا' : 'Approved by landowner',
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
                                    '${rtl ? 'مینیجر کی رائے' : 'MANAGER FEEDBACK'} · ${task.fbBy}'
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
                    ? _liveFooter(context, rtl)
                    : switch (task.status) {
                  TaskStatus.assigned => PrimaryButton(
                      label: rtl ? 'کام شروع کریں' : 'Start task',
                      height: 56,
                      fontSize: 11,
                      track: .14,
                      onTap: () => context.read<AppState>().startWorkerTask(task),
                    ),
                  TaskStatus.inProgress => PrimaryButton(
                      label: rtl ? 'تصویری ثبوت بھیجیں' : 'Submit photo proof',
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
      ),
    );
  }

  /// A real job: the worker reports it done, or not done after all. Photo
  /// proof is filed by the manager on the task — the server has no upload for
  /// a worker, who cannot reach the parcel the task belongs to.
  Widget _liveFooter(BuildContext context, bool rtl) {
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
          showToast(context, e is AppException ? e.message : (rtl ? 'محفوظ نہیں ہوا' : 'Could not save. Try again.'));
        }
      }
    }

    return done
        ? OutlineActionButton(
            label: rtl ? 'ابھی مکمل نہیں' : 'Not done yet',
            height: 56,
            color: AppColors.muted,
            borderColor: AppColors.hair,
            fontSize: 11,
            track: .14,
            onTap: toggle,
          )
        : PrimaryButton(
            label: rtl ? 'مکمل کریں' : 'Mark done',
            height: 56,
            fontSize: 11,
            track: .14,
            onTap: toggle,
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
