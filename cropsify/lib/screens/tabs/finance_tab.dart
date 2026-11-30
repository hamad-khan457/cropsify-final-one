import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../data/api/app_exception.dart';
import '../budget_editor_screen.dart';
import '../expense_screen.dart';
import '../parcel_budget_screen.dart';
import '../profit_loss_screen.dart';
import '../vendors_screen.dart';

/// The ledger (FR7.1-FR7.5).
///
/// The headline figures here were literal constants — `money(1632000)` committed
/// of "PKR 2.4M" at 68% — printed under a signed-in landowner's own account. They
/// now come from `GET /finance/summary`, where allocation and utilisation are
/// derived from approved expenses on the server rather than from any running
/// total a client could drift from.
/// Same palette the admin panel's financial oversight uses, so a category is the
/// same colour wherever it is charted.
Color _categoryColor(String category) => switch (category) {
      'fertiliser' => AppColors.moss,
      'pesticide' => AppColors.clay,
      'seed' => AppColors.brass,
      'labour' => AppColors.slate,
      'irrigation' => const Color(0xFF3E7C8A),
      'machinery' => const Color(0xFF6B5B8A),
      'transport' => AppColors.amber,
      _ => AppColors.faint,
    };

class FinanceTab extends StatelessWidget {
  const FinanceTab({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final pending = app.expenses.where((x) => x.status == 'Pending').toList();

    final summary = app.financeSummary;
    final allocated = summary?.allocatedPkr ?? 0;
    final committed = (summary?.approvedPkr ?? 0) + (summary?.pendingPkr ?? 0);
    // A budget of zero is not 0% used, it is "no budget set" — dividing would
    // print 0% and read as plenty of room.
    final utilisation = allocated > 0 ? (committed / allocated).clamp(0.0, 1.0) : null;

    // The server computes each share so every client draws the same donut.
    final slices = (summary?.byCategory ?? const [])
        .where((c) => c.pct > 0)
        .map((c) => DonutSlice(
              label: c.category,
              pct: c.pct,
              color: _categoryColor(c.category),
            ))
        .toList();

    final budgetLines = app.budgets.map((b) => b.toBudgetLine()).toList();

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
              Text(
                  allocated > 0
                      ? 'COMMITTED OF ${money(allocated.round())}'
                      : 'COMMITTED',
                  style: AppText.kicker(size: 8.5, letterSpacing: .18)),
              const SizedBox(height: 10),
              Text(money(committed.round()),
                  style: AppText.serif(size: 42, color: AppColors.forest, height: 1)),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                      child: ProgressLine(
                          pct: utilisation ?? 0,
                          color: AppColors.brass,
                          track: const Color(0xFFE7E1D3),
                          thickness: 2)),
                  const SizedBox(width: 14),
                  Text(utilisation == null ? '—' : '${(utilisation * 100).round()}%',
                      style: AppText.serif(size: 17, color: AppColors.brass)),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                  allocated > 0
                      ? '${money((summary?.remainingPkr ?? 0).round())} remains for the season'
                      : 'No season budget set yet, so there is nothing to measure '
                          'spending against.',
                  style: AppText.sans(
                      size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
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
                    CustomPaint(size: const Size(118, 118), painter: _DonutPainter(slices)),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('INPUTS', style: AppText.kicker(color: const Color(0xFFA7ADA2), size: 8, letterSpacing: .16)),
                        Text('${slices.length}', style: AppText.serif(size: 22, height: 1.1)),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 22),
              Expanded(
                child: Column(
                  children: (slices.isEmpty
                          ? const <DonutSlice>[]
                          : slices)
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
        if (slices.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Text('Nothing approved yet, so there is no breakdown to show.',
                style: AppText.sans(
                    size: 12, color: AppColors.muted, weight: FontWeight.w400)),
          ),
        const SizedBox(height: 18),
        // M7 FE-4: what each crop cycle cost and earned.
        OutlineActionButton(
          label: 'Profit & loss',
          icon: Icons.query_stats,
          height: 44,
          fontSize: 9.5,
          color: AppColors.forest,
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const ProfitLossScreen())),
        ),
        const SizedBox(height: 10),
        OutlineActionButton(
          label: 'Vendors',
          icon: Icons.storefront_outlined,
          height: 44,
          fontSize: 9.5,
          color: AppColors.forest,
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const VendorsScreen())),
        ),
        const SizedBox(height: 10),
        OutlineActionButton(
          label: 'Email me this report',
          icon: Icons.mail_outline,
          height: 44,
          fontSize: 9.5,
          color: AppColors.forest,
          onTap: () => showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            backgroundColor: AppColors.paper,
            builder: (_) => const _EmailReportSheet(),
          ),
        ),
        const SizedBox(height: 26),
        SectionHeaderRow(
          title: 'By parcel',
          trailing: TextButton.icon(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const BudgetEditorScreen())),
            icon: const Icon(Icons.add, size: 14, color: AppColors.brass),
            label: Text('BUDGET',
                style: AppText.kicker(color: AppColors.brass, size: 9, letterSpacing: .16)),
          ),
        ),
        if (budgetLines.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Text(
                'No budgets allocated yet. Set one per parcel and season to see '
                'spending measured against it.',
                style: AppText.sans(
                    size: 12.5, color: AppColors.muted,
                    weight: FontWeight.w400, height: 1.55)),
          ),
        ...budgetLines.map((b) => InkWell(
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

/// Pick the parcel and season, then the server mails the report to the
/// landowner's verified address (FR7.5, M7 FE-6): the full transaction log and a
/// summary by parcel and category. Its totals are the same rows the summary is
/// built from, so they match what this tab shows.
class _EmailReportSheet extends StatefulWidget {
  const _EmailReportSheet();

  @override
  State<_EmailReportSheet> createState() => _EmailReportSheetState();
}

class _EmailReportSheetState extends State<_EmailReportSheet> {
  String? parcelId;
  String? season;
  String format = 'csv';
  bool _sending = false;
  String? _error;

  Future<void> _send() async {
    setState(() { _sending = true; _error = null; });
    try {
      final sent = await context
          .read<AppState>()
          .emailFinanceReport(parcelId: parcelId, season: season, format: format);
      if (!mounted) return;
      Navigator.of(context).pop();
      showToast(context,
          'Report with ${sent.count} expense${sent.count == 1 ? '' : 's'} sent to ${sent.sentTo}');
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final seasons = {for (final b in app.budgets) b.season}.toList()..sort();

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 26),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Email me this report', style: AppText.serif(size: 22)),
            const SizedBox(height: 6),
            Text('Every expense, with links to the receipts, and a summary by parcel '
                'and category, sent to your verified email. CSV opens in Excel; PDF is '
                'for printing.',
                style: AppText.sans(size: 11.5, color: AppColors.muted,
                    weight: FontWeight.w400, height: 1.5)),
            const SizedBox(height: 18),
            const FieldLabel('Parcel'),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _chip('All parcels', parcelId == null, () => setState(() => parcelId = null)),
                ...app.parcelChoices.map((c) =>
                    _chip(c.name, parcelId == c.id, () => setState(() => parcelId = c.id))),
              ],
            ),
            if (seasons.isNotEmpty) ...[
              const SizedBox(height: 18),
              const FieldLabel('Season'),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _chip('All seasons', season == null, () => setState(() => season = null)),
                  ...seasons.map((s) => _chip(s, season == s, () => setState(() => season = s))),
                ],
              ),
            ],
            const SizedBox(height: 18),
            const FieldLabel('Format'),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: [
                _chip('CSV', format == 'csv', () => setState(() => format = 'csv')),
                _chip('PDF', format == 'pdf', () => setState(() => format = 'pdf')),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(_error!,
                  style: AppText.sans(size: 12, color: AppColors.clay, weight: FontWeight.w500)),
            ],
            const SizedBox(height: 24),
            PrimaryButton(
              label: 'Send report',
              loading: _sending,
              onTap: _sending ? null : _send,
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, bool on, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: on ? AppColors.brassWash : Colors.transparent,
          border: Border.all(color: on ? AppColors.brass : AppColors.line2),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(label,
            style: AppText.sans(
                size: 12,
                color: on ? AppColors.brassDeep : AppColors.muted,
                weight: FontWeight.w600)),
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
