import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class IrrigationScreen extends StatelessWidget {
  const IrrigationScreen({super.key});

  static const _plan = [
    (day: 'Thu', action: 'No irrigation — rain expected', note: '12mm', dot: AppColors.slate),
    (day: 'Fri', action: 'No irrigation — rain expected', note: '12mm', dot: AppColors.slate),
    (day: 'Sat', action: 'Irrigate north section', note: '2h · canal', dot: AppColors.moss),
    (day: 'Sun', action: 'Monitor soil moisture', note: '—', dot: AppColors.stone),
  ];

  void _openAssign(BuildContext context) {
    final app = context.read<AppState>();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: const Color(0x8C101A14),
      builder: (sheetContext) => SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(26, 26, 26, 20),
          decoration: const BoxDecoration(color: AppColors.linen),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Assign irrigation', style: AppText.serif(size: 24)),
              const SizedBox(height: 4),
              const Kicker('Choose a worker'),
              const SizedBox(height: 16),
              ...app.workers.map((w) => InkWell(
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      showToast(context, '${w.name} assigned to this cycle');
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      decoration:
                          const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                      child: Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                                shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                            child: Center(child: Text(w.initials, style: AppText.serif(size: 13))),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(w.name, style: AppText.sans(size: 13.5, weight: FontWeight.w600)),
                                const SizedBox(height: 2),
                                Text(w.role,
                                    style: AppText.sans(
                                        size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right, size: 15, color: Color(0xFFC3CBC4)),
                        ],
                      ),
                    ),
                  )),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: TextButton(
                  onPressed: () => Navigator.of(sheetContext).pop(),
                  child: Text('Cancel',
                      style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w500)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Irrigation plan'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(color: AppColors.card, border: Border.all(color: AppColors.line)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Kicker('Recommendation · Chak 12 North', size: 8.5),
                        const SizedBox(height: 10),
                        Text(
                          'Soil moisture is adequate at 62%. Hold irrigation until Saturday — 24mm of rain is forecast Thursday and Friday.',
                          style: AppText.sans(
                              size: 13, color: AppColors.moss, weight: FontWeight.w400, height: 1.6),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  const SectionHeaderRow(title: 'This week'),
                  ..._plan.map((r) => Container(
                        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
                        decoration:
                            const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 36,
                              child: Text(r.day, style: AppText.serif(size: 13, color: AppColors.brass)),
                            ),
                            const SizedBox(width: 14),
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(shape: BoxShape.circle, color: r.dot),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(r.action, style: AppText.sans(size: 13, weight: FontWeight.w600)),
                            ),
                            const SizedBox(width: 10),
                            Text(r.note,
                                style: AppText.sans(
                                    size: 10.5, color: AppColors.muted, weight: FontWeight.w400)),
                          ],
                        ),
                      )),
                  const SizedBox(height: 18),
                  PrimaryButton(
                    label: 'Assign to worker',
                    height: 54,
                    onTap: () => _openAssign(context),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
