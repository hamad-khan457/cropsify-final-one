import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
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

  void _approve() {
    context.read<AppState>().approveTask(widget.task);
    showToast(context, 'Task approved');
    Navigator.of(context).pop();
  }

  void _confirmReject() {
    if (feedback.text.trim().isEmpty) {
      showToast(context, 'Feedback is required to reject');
      return;
    }
    context.read<AppState>().rejectTask(widget.task);
    showToast(context, 'Task rejected — manager notified');
    Navigator.of(context).pop();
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
                        Text(t.status.label.toUpperCase(), style: AppText.kicker(color: t.status.color, size: 8.5)),
                        const SizedBox(height: 9),
                        Text(t.title, style: AppText.serif(size: 26, height: 1.18)),
                        const SizedBox(height: 8),
                        Kicker('${t.parcel} — ${t.mgr}', size: 10.5),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Kicker('Photo proof'),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: _photo(const Color(0xFF3A4E3E), t.gps)),
                      const SizedBox(width: 8),
                      Expanded(child: _photo(const Color(0xFF44583C), t.when)),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    margin: const EdgeInsets.only(top: 16),
                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line), bottom: BorderSide(color: AppColors.line))),
                    child: Text.rich(TextSpan(
                      style: AppText.sans(size: 12.5, color: AppColors.moss, weight: FontWeight.w400, height: 1.6),
                      children: const [
                        TextSpan(text: 'Success criteria — ', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink)),
                        TextSpan(text: 'even coverage across the field, no visible spillage, before-and-after photos attached.'),
                      ],
                    )),
                  ),
                  if (rejecting) ...[
                    const SizedBox(height: 18),
                    Kicker('Rejection feedback (required)', color: AppColors.clay),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(border: Border.all(color: const Color(0xFFE4CFC8)), borderRadius: BorderRadius.circular(3), color: AppColors.card),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                      child: TextField(
                        controller: feedback,
                        maxLines: 4,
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
                  Expanded(
                    child: OutlineActionButton(label: 'Reject', height: 56, color: AppColors.clay, borderColor: const Color(0xFFE4CFC8), onTap: () => setState(() => rejecting = true)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: PrimaryButton(
                      label: rejecting ? 'Confirm rejection' : 'Approve task',
                      height: 56,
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

  Widget _photo(Color color, String caption) {
    return AspectRatio(
      aspectRatio: 1,
      child: Container(
        color: color,
        alignment: Alignment.bottomLeft,
        padding: const EdgeInsets.all(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(border: Border.all(color: Colors.white.withOpacity(.4))),
          child: Text(caption.isEmpty ? '—' : caption, style: AppText.sans(size: 8, color: AppColors.cream, weight: FontWeight.w400)),
        ),
      ),
    );
  }
}
