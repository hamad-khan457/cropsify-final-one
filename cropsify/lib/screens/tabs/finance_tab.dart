import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/sample_data.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../expense_screen.dart';
import '../parcel_budget_screen.dart';

class FinanceTab extends StatelessWidget {
  const FinanceTab({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final pending = app.expenses.where((x) => x.status == 'Pending').toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        const Kicker('Season 2026', track: .24),
        const SizedBox(height: 9),
        Text('Ledger', style: AppText.serif(size: 31, height: 1.16)),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 22),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('COMMITTED OF PKR 2.4M', style: AppText.kicker(size: 8.5, letterSpacing: .18)),
              const SizedBox(height: 10),
              Text(money(1632000), style: AppText.serif(size: 42, color: AppColors.forest, height: 1)),
              const SizedBox(height: 18),
              Row(
                children: [
                  const Expanded(child: ProgressLine(pct: .68, color: AppColors.brass, track: Color(0xFFE7E1D3), thickness: 2)),
                  const SizedBox(width: 14),
                  Text('68%', style: AppText.serif(size: 17, color: AppColors.brass)),
                ],
              ),
              const SizedBox(height: 12),
              Text('${money(768000)} remains for the season', style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 26),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 118,
                height: 118,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(size: const Size(118, 118), painter: _DonutPainter(SampleData.donut)),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('INPUTS', style: AppText.kicker(color: const Color(0xFFA7ADA2), size: 8, letterSpacing: .16)),
                        Text('5', style: AppText.serif(size: 22, height: 1.1)),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 22),
              Expanded(
                child: Column(
                  children: SampleData.donut
                      .map((d) => Container(
                            padding: const EdgeInsets.symmetric(vertical: 7),
                            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFEDE8DD)))),
                            child: Row(
                              children: [
                                Container(width: 14, height: 2, color: d.color),
                                const SizedBox(width: 10),
                                Expanded(child: Text(d.label.toUpperCase(), style: AppText.kicker(color: AppColors.moss, size: 10.5, letterSpacing: .1))),
                                Text('${d.pct}%', style: AppText.serif(size: 15)),
                              ],
                            ),
                          ))
                      .toList(),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 26),
        const SectionHeaderRow(title: 'By parcel'),
        ...SampleData.budgets.map((b) => InkWell(
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ParcelBudgetScreen(budget: b))),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(b.name, style: AppText.sans(size: 12.5, weight: FontWeight.w700)),
                      Text('${money(b.spent)} / ${money(b.cap)}', style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                    ],
                  ),
                  const SizedBox(height: 11),
                  Row(
                    children: [
                      Expanded(child: ProgressLine(pct: b.pct / 100, color: b.color, track: const Color(0xFFE7E1D3), thickness: 1.5)),
                      const SizedBox(width: 12),
                      Text('${b.pct}%', style: AppText.serif(size: 14, color: b.color)),
                      const SizedBox(width: 12),
                      const Icon(Icons.chevron_right, size: 13, color: Color(0xFFC3CBC4)),
                    ],
                  ),
                ],
              ),
            ),
          )),
        const SizedBox(height: 26),
        const SectionHeaderRow(title: 'Awaiting approval'),
        if (pending.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 44, horizontal: 10),
            child: Column(
              children: [
                Text('All settled', style: AppText.serif(size: 20, color: AppColors.muted)),
                const SizedBox(height: 6),
                Text('No expenses to review.', style: AppText.sans(size: 11.5, color: const Color(0xFFA7ADA2), weight: FontWeight.w400)),
              ],
            ),
          ),
        ...pending.map((x) => _ExpenseCard(expense: x)),
      ],
    );
  }
}

class _ExpenseCard extends StatelessWidget {
  final ExpenseItem expense;
  const _ExpenseCard({required this.expense});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ExpenseScreen(expense: expense))),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 2),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(expense.cat.toUpperCase(), style: AppText.kicker(color: AppColors.brass, size: 8.5, letterSpacing: .18)),
                  const SizedBox(height: 6),
                  Text(expense.title, style: AppText.serif(size: 20, height: 1.26)),
                  const SizedBox(height: 4),
                  Text('${expense.mgr} — ${expense.date}', style: AppText.sans(size: 11, color: const Color(0xFF9AA095), weight: FontWeight.w400)),
                  if (expense.dup) ...[
                    const SizedBox(height: 9),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.warning_amber_outlined, size: 12, color: AppColors.clay),
                        const SizedBox(width: 7),
                        Text('POSSIBLE DUPLICATE', style: AppText.kicker(color: AppColors.clay, size: 8.5, letterSpacing: .16)),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(expense.amountStr, style: AppText.serif(size: 19)),
          ],
        ),
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  final List<DonutSlice> slices;
  _DonutPainter(this.slices);
  @override
  void paint(Canvas canvas, Size size) {
    // `<circle cx=59 cy=59 r=52 stroke-width=7>` — the ring sits 7px in.
    final rect = Rect.fromLTWH(7, 7, size.width - 14, size.height - 14);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..color = const Color(0xFFE7E1D3);
    canvas.drawArc(rect, 0, 2 * math.pi, false, track);
    double start = -math.pi / 2;
    for (final s in slices) {
      final sweep = s.pct / 100 * 2 * math.pi;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7
        ..color = s.color;
      canvas.drawArc(rect, start, sweep, false, paint);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) => false;
}
