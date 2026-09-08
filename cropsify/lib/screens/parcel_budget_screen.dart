import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';

class ParcelBudgetScreen extends StatelessWidget {
  final BudgetLine budget;
  const ParcelBudgetScreen({super.key, required this.budget});
  @override
  Widget build(BuildContext context) {
    final lines = SampleData.parcelExpenseBreakdown(budget.name);
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: budget.name, subtitle: 'Season 2026'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line))),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${money(budget.spent)} of ${money(budget.cap)}', style: AppText.serif(size: 34, color: AppColors.forest, height: 1)),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(child: ProgressLine(pct: budget.pct / 100, color: budget.color, track: const Color(0xFFE7E1D3), thickness: 2)),
                            const SizedBox(width: 12),
                            Text('${budget.pct}%', style: AppText.serif(size: 16, color: budget.color)),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  SectionHeaderRow(title: 'Breakdown'),
                  ...lines.map((l) => Container(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                        child: Row(
                          children: [
                            Expanded(child: Text(l.$1, style: AppText.sans(size: 13, weight: FontWeight.w600))),
                            Text(money(l.$2), style: AppText.serif(size: 16)),
                          ],
                        ),
                      )),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
