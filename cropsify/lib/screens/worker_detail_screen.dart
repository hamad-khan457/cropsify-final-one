import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'thread_screen.dart';

class WorkerDetailScreen extends StatefulWidget {
  final Worker worker;
  const WorkerDetailScreen({super.key, required this.worker});
  @override
  State<WorkerDetailScreen> createState() => _WorkerDetailScreenState();
}

class _WorkerDetailScreenState extends State<WorkerDetailScreen> {
  final feedback = TextEditingController();
  int rating = 5;

  @override
  void dispose() {
    feedback.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.worker;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: w.name, subtitle: '${w.role} — ${w.gps}'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line))),
                    child: Row(
                      children: [
                        _stat(w.rating.toStringAsFixed(1), 'Rating', AppColors.brass, right: true),
                        _stat('${w.days}', 'Days worked', AppColors.ink, right: true),
                        _stat(money(w.wage), 'Daily wage', AppColors.moss),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  const Kicker('This week'),
                  const SizedBox(height: 12),
                  Row(
                    children: SampleData.attendance
                        .map((a) => Expanded(
                              child: Column(
                                children: [
                                  Container(
                                    height: 40,
                                    margin: const EdgeInsets.symmetric(horizontal: 2),
                                    color: a.present ? AppColors.moss : const Color(0xFFE7E1D3),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(a.day.toUpperCase(), style: AppText.kicker(size: 7.5)),
                                ],
                              ),
                            ))
                        .toList(),
                  ),
                  const SizedBox(height: 26),
                  const Kicker('Rate this worker'),
                  const SizedBox(height: 12),
                  Row(
                    children: List.generate(5, (i) {
                      final on = i < rating;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: InkWell(
                          onTap: () => setState(() => rating = i + 1),
                          child: Icon(on ? Icons.star : Icons.star_border, size: 24, color: AppColors.brass),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 18),
                  FieldLabel('Feedback'),
                  const SizedBox(height: 8),
                  Container(
                    decoration: BoxDecoration(border: Border.all(color: AppColors.line2), borderRadius: BorderRadius.circular(3), color: AppColors.card),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: TextField(
                      controller: feedback,
                      maxLines: 4,
                      style: AppText.sans(size: 14, weight: FontWeight.w400),
                      decoration: InputDecoration(border: InputBorder.none, hintText: 'How did this worker perform…', hintStyle: AppText.sans(size: 14, color: AppColors.faint, weight: FontWeight.w400)),
                    ),
                  ),
                  const SizedBox(height: 22),
                  PrimaryButton(label: 'Save rating', height: 54, onTap: () {
                    showToast(context, 'Rating saved');
                    Navigator.of(context).maybePop();
                  }),
                  const SizedBox(height: 8),
                  OutlineActionButton(
                    label: 'Message ${w.name.split(' ').first}',
                    height: 52,
                    color: AppColors.forest,
                    icon: Icons.chat_bubble_outline,
                    onTap: () {
                      final thread = SampleData.threads.firstWhere((t) => t.name == w.name, orElse: () => SampleData.threads.first);
                      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ThreadScreen(thread: thread)));
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String value, String label, Color color, {bool right = false}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 4),
        decoration: right ? const BoxDecoration(border: Border(right: BorderSide(color: AppColors.line))) : null,
        alignment: Alignment.center,
        child: Column(
          children: [
            Text(value, style: AppText.serif(size: 20, color: color)),
            const SizedBox(height: 4),
            Kicker(label, size: 8),
          ],
        ),
      ),
    );
  }
}
