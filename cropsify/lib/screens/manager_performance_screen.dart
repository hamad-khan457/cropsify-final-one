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

  @override
  void dispose() {
    feedback.dispose();
    super.dispose();
  }

  /// Turns a "48/52" tally into a completion percentage.
  String get _completion {
    final parts = widget.manager.done.split('/');
    if (parts.length != 2) return '—';
    final done = int.tryParse(parts[0]);
    final total = int.tryParse(parts[1]);
    if (done == null || total == null || total == 0) return '—';
    return '${(done / total * 100).round()}%';
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.manager;
    final parcels = SampleData.parcels
        .where((p) => SampleData.parcelManagerId[p.name] == m.id)
        .toList();
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Performance'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(0, 14, 0, 22),
                    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.ink))),
                    child: Row(
                      children: [
                        Container(
                          width: 60,
                          height: 60,
                          decoration:
                              BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                          child: Center(child: Text(m.initials, style: AppText.serif(size: 20))),
                        ),
                        const SizedBox(width: 15),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(m.name, style: AppText.serif(size: 26, height: 1.05)),
                              const SizedBox(height: 6),
                              Kicker('${m.loc} — ${m.exp}', size: 9.5, track: .16),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: AppColors.line)),
                    ),
                    child: Row(
                      children: [
                        _stat(m.rating.toStringAsFixed(1), 'Rating', AppColors.brass, right: true),
                        _stat(_completion, 'Completion', AppColors.moss, right: true),
                        _stat('${m.overdue}', 'Overdue', AppColors.clay),
                      ],
                    ),
                  ),
                  // The two tallies sit side by side, split by a hairline.
                  IntrinsicHeight(
                    child: Container(
                      decoration: const BoxDecoration(
                        border: Border(bottom: BorderSide(color: AppColors.line)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: _kv('Tasks done', m.done, AppColors.ink)),
                          Expanded(child: _kv('Expense accuracy', m.acc, AppColors.moss, left: true)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  const SectionHeaderRow(title: 'Assigned parcels'),
                  const SizedBox(height: 4),
                  if (parcels.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 22),
                      child: Text('No parcels assigned yet.',
                          style: AppText.sans(size: 12, color: AppColors.faint, weight: FontWeight.w400)),
                    ),
                  ...parcels.map((p) => InkWell(
                        onTap: () => Navigator.of(context)
                            .push(MaterialPageRoute(builder: (_) => ParcelDetailScreen(parcel: p))),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 2),
                          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(p.name, style: AppText.serif(size: 18, height: 1.1)),
                                    const SizedBox(height: 3),
                                    Kicker('${p.loc} — ${p.crop}', size: 9, track: .12),
                                  ],
                                ),
                              ),
                              const Icon(Icons.chevron_right, size: 14, color: Color(0xFFC3CBC4)),
                            ],
                          ),
                        ),
                      )),
                  const SizedBox(height: 22),
                  const SectionHeaderRow(title: 'Rate this month'),
                  const SizedBox(height: 18),
                  Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: const Color(0xFFCFC7B6)),
                      borderRadius: BorderRadius.circular(3),
                      color: AppColors.card,
                    ),
                    height: 80,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    child: TextField(
                      controller: feedback,
                      maxLines: null,
                      expands: true,
                      textAlignVertical: TextAlignVertical.top,
                      style: AppText.sans(size: 14, weight: FontWeight.w400),
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        hintText: 'Note strengths, issues, or training needs…',
                        hintStyle: AppText.sans(size: 14, color: AppColors.faint, weight: FontWeight.w400),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  OutlineActionButton(
                    label: 'Message ${m.name}',
                    height: 52,
                    color: AppColors.forest,
                    borderColor: const Color(0xFFCFC7B6),
                    onTap: () {
                      final thread = SampleData.threads.firstWhere(
                        (t) => t.name == m.name,
                        orElse: () => SampleData.threads.first,
                      );
                      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ThreadScreen(thread: thread)));
                    },
                  ),
                  const SizedBox(height: 8),
                  PrimaryButton(
                    label: 'Save rating',
                    height: 54,
                    track: .22,
                    onTap: () {
                      showToast(context, 'Rating saved');
                      Navigator.of(context).maybePop();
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

  Widget _kv(String label, String value, Color color, {bool left = false}) {
    return Container(
      padding: EdgeInsets.fromLTRB(left ? 14 : 0, 16, 0, 16),
      decoration:
          left ? const BoxDecoration(border: Border(left: BorderSide(color: AppColors.line))) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Kicker(label, size: 8, track: .14),
          const SizedBox(height: 4),
          Text(value, style: AppText.serif(size: 19, color: color)),
        ],
      ),
    );
  }

  Widget _stat(String value, String label, Color color, {bool right = false}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: right ? const BoxDecoration(border: Border(right: BorderSide(color: AppColors.line))) : null,
        alignment: Alignment.center,
        child: Column(
          children: [
            Text(value, style: AppText.serif(size: 19, color: color)),
            const SizedBox(height: 3),
            Kicker(label, size: 7.5, track: .12, color: const Color(0xFFA7ADA2)),
          ],
        ),
      ),
    );
  }
}
