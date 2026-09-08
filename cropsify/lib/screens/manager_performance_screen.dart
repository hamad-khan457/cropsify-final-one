import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'parcel_detail_screen.dart';
import 'thread_screen.dart';

class ManagerPerformanceScreen extends StatefulWidget {
  final ManagerProfile manager;
  const ManagerPerformanceScreen({super.key, required this.manager});
  @override
  State<ManagerPerformanceScreen> createState() => _ManagerPerformanceScreenState();
}

class _ManagerPerformanceScreenState extends State<ManagerPerformanceScreen> {
  final feedback = TextEditingController();
  int rating = 5;

  @override
  void dispose() {
    feedback.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.manager;
    final parcels = SampleData.parcels.where((p) => p.loc == m.loc).toList();
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: m.name, subtitle: '${m.loc} — ${m.exp}'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line))),
                    child: Row(
                      children: [
                        _stat(m.rating.toStringAsFixed(1), 'Rating', AppColors.brass, right: true),
                        _stat(m.done, 'Done', AppColors.ink, right: true),
                        _stat('${m.overdue}', 'Overdue', AppColors.clay, right: true),
                        _stat(m.acc, 'Accuracy', AppColors.moss),
                      ],
                    ),
                  ),
                  const SizedBox(height: 26),
                  SectionHeaderRow(title: 'Assigned parcels'),
                  if (parcels.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 22),
                      child: Text('No parcels in this district.', style: AppText.sans(size: 12, color: AppColors.faint, weight: FontWeight.w400)),
                    ),
                  ...parcels.map((p) => InkWell(
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ParcelDetailScreen(parcel: p))),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(p.name, style: AppText.sans(size: 14, weight: FontWeight.w600)),
                                    const SizedBox(height: 3),
                                    Kicker('${p.acres} acres — ${p.crop}', size: 9.5),
                                  ],
                                ),
                              ),
                              const Icon(Icons.chevron_right, size: 16, color: Color(0xFFC3CBC4)),
                            ],
                          ),
                        ),
                      )),
                  const SizedBox(height: 26),
                  const Kicker('Rate this manager'),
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
                  const SizedBox(height: 16),
                  Container(
                    decoration: BoxDecoration(border: Border.all(color: AppColors.line2), borderRadius: BorderRadius.circular(3), color: AppColors.card),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: TextField(
                      controller: feedback,
                      maxLines: 4,
                      style: AppText.sans(size: 14, weight: FontWeight.w400),
                      decoration: InputDecoration(border: InputBorder.none, hintText: 'Feedback for this season…', hintStyle: AppText.sans(size: 14, color: AppColors.faint, weight: FontWeight.w400)),
                    ),
                  ),
                  const SizedBox(height: 22),
                  PrimaryButton(label: 'Save rating', height: 54, onTap: () {
                    showToast(context, 'Rating saved');
                    Navigator.of(context).maybePop();
                  }),
                  const SizedBox(height: 8),
                  OutlineActionButton(
                    label: 'Message ${m.name.split(' ').first}',
                    height: 52,
                    color: AppColors.forest,
                    icon: Icons.chat_bubble_outline,
                    onTap: () {
                      final thread = SampleData.threads.firstWhere((t) => t.name == m.name, orElse: () => SampleData.threads.first);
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
            Text(value, style: AppText.serif(size: 18, color: color)),
            const SizedBox(height: 4),
            Kicker(label, size: 7.5),
          ],
        ),
      ),
    );
  }
}
