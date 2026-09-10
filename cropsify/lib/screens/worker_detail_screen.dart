import 'package:flutter/material.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';

class WorkerDetailScreen extends StatefulWidget {
  final Worker worker;
  const WorkerDetailScreen({super.key, required this.worker});
  @override
  State<WorkerDetailScreen> createState() => _WorkerDetailScreenState();
}

class _WorkerDetailScreenState extends State<WorkerDetailScreen> {
  final feedback = TextEditingController();

  /// Last ten working days, GPS-verified.
  static const _attendance = [true, true, true, false, true, true, true, true, true, true];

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
            const SubScreenHeader(title: 'Worker'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration:
                            BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                        child: Center(child: Text(w.initials, style: AppText.serif(size: 16))),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(w.name, style: AppText.serif(size: 24, height: 1.15)),
                            const SizedBox(height: 4),
                            Kicker('${w.role} — ${w.gps}', size: 9.5),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  Container(
                    decoration: const BoxDecoration(
                      border:
                          Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line)),
                    ),
                    child: Row(
                      children: [
                        _stat(w.rating > 0 ? w.rating.toStringAsFixed(1) : '—', 'Rating', AppColors.brass,
                            right: true),
                        _stat('${w.days}', 'Days', AppColors.ink, right: true),
                        _stat(money(w.wage), 'Daily wage', AppColors.moss),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                    decoration: const BoxDecoration(color: AppColors.forest),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('EARNED THIS MONTH',
                                  style: AppText.kicker(color: AppColors.brass, size: 8.5)),
                              const SizedBox(height: 4),
                              Text('${w.days} verified days',
                                  style: AppText.sans(
                                      size: 11, color: const Color(0xFFC7CFC3), weight: FontWeight.w400)),
                            ],
                          ),
                        ),
                        Text(money(w.wage * w.days),
                            style: AppText.serif(size: 26, color: AppColors.cream)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  const SectionHeaderRow(title: 'Attendance'),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Row(
                      children: _attendance
                          .map((present) => Expanded(
                                child: Container(
                                  height: 34,
                                  margin: const EdgeInsets.only(right: 5),
                                  color: present ? AppColors.moss : const Color(0xFFE4CFC8),
                                ),
                              ))
                          .toList(),
                    ),
                  ),
                  const Kicker('Last 10 working days · GPS-verified', size: 8.5),
                  const SizedBox(height: 24),
                  const SectionHeaderRow(title: 'Feedback'),
                  const SizedBox(height: 14),
                  Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: const Color(0xFFCFC7B6)),
                      borderRadius: BorderRadius.circular(3),
                      color: AppColors.card,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: TextField(
                      controller: feedback,
                      maxLines: 3,
                      style: AppText.sans(size: 14, weight: FontWeight.w400),
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        hintText: 'Note performance, coaching, or training needs…',
                        hintStyle: AppText.sans(size: 14, color: AppColors.faint, weight: FontWeight.w400),
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  PrimaryButton(
                    label: 'Save feedback',
                    height: 54,
                    onTap: () {
                      showToast(context, 'Feedback saved for ${w.name}');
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

  Widget _stat(String value, String label, Color color, {bool right = false}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: right ? const BoxDecoration(border: Border(right: BorderSide(color: AppColors.line))) : null,
        alignment: Alignment.center,
        child: Column(
          children: [
            Text(value, style: AppText.serif(size: 22, color: color)),
            const SizedBox(height: 5),
            Kicker(label, size: 8),
          ],
        ),
      ),
    );
  }
}
