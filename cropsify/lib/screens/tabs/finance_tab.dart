import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/ui_kit.dart';
import '../../data/api/app_exception.dart';
import '../budget_editor_screen.dart';
import '../expense_decision.dart';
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
      'irrigation' => AppColors.teal,
      'machinery' => const Color(0xFF6B5B8A),
      'transport' => AppColors.amber,
      _ => AppColors.faint,
    };

/// "412k", "1.26M" — the short amounts on the parcel rows.
String _short(num pkr) {
  final v = pkr.abs();
  if (v >= 1e6) return '${(pkr / 1e6).toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '')}M';
  if (v >= 1e3) return '${(pkr / 1e3).round()}k';
  return '${pkr.round()}';
}

class FinanceTab extends StatelessWidget {
  const FinanceTab({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final pending = app.expenses.where((x) => x.status == 'Pending').toList();
    final pendingTotal = pending.fold<int>(0, (sum, x) => sum + x.amount);

    final summary = app.financeSummary;
    final budgetLines = app.budgets.map((b) => b.toBudgetLine()).toList();
    final slices = (summary?.byCategory ?? const [])
        .where((c) => c.pct > 0)
        .map((c) => DonutSlice(label: c.category, pct: c.pct, color: _categoryColor(c.category)))
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        const PageTitle(kicker: 'Season 2026', title: 'Ledger'),
        const SizedBox(height: 20),
        _SummaryCard(
          allocated: summary?.allocatedPkr ?? 0,
          remaining: summary?.remainingPkr ?? 0,
        ),

        SectionHeader(
          'Needs your approval',
          trailing: pending.isEmpty ? null : SoftPill('${pending.length} · ${money(pendingTotal)}'),
        ),
        if (pending.isEmpty)
          AppCard(
            padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 16),
            child: Column(children: [
              Text('All settled', style: AppText.serif(size: 20, color: AppColors.muted)),
              const SizedBox(height: 6),
              Text('No expenses to review.',
                  style: AppText.sans(size: 11.5, color: AppColors.faint, weight: FontWeight.w400)),
            ]),
          ),
        for (final x in pending) _ExpenseCard(key: ValueKey(x.id), expense: x),

        SectionHeader(
          'By parcel',
          trailing: TextButton.icon(
            style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
            onPressed: () =>
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BudgetEditorScreen())),
            icon: const Icon(Icons.add, size: 14, color: AppColors.brassDeep),
            label: Text('BUDGET', style: AppText.kicker(color: AppColors.brassDeep, size: 9, letterSpacing: .16)),
          ),
        ),
        if (budgetLines.isEmpty)
          Text(
              'No budgets allocated yet. Set one per parcel and season to see '
              'spending measured against it.',
              style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.55))
        else
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(children: [
              for (var i = 0; i < budgetLines.length; i++) ...[
                if (i > 0) const Divider(height: 1, color: AppColors.line),
                _BudgetRow(line: budgetLines[i]),
              ],
            ]),
          ),

        const SectionHeader('Where the money went'),
        if (slices.isEmpty)
          Text('Nothing approved yet, so there is no breakdown to show.',
              style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400))
        else
          _SpendBreakdown(slices: slices),

        const SizedBox(height: 22),
        Row(children: [
          Expanded(
            child: _ReportTile(
              icon: Icons.query_stats,
              label: 'Profit & loss',
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProfitLossScreen())),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _ReportTile(
              icon: Icons.storefront_outlined,
              label: 'Vendors',
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VendorsScreen())),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _ReportTile(
              icon: Icons.mail_outline,
              label: 'Email report',
              onTap: () => showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                backgroundColor: AppColors.paper,
                builder: (_) => const _EmailReportSheet(),
              ),
            ),
          ),
        ]),
      ],
    );
  }
}

/// What is left of the season's budget, on the dark card. Every figure is the
/// server's: spent is the allocation less what the server says remains.
class _SummaryCard extends StatelessWidget {
  final double allocated;
  final double remaining;
  const _SummaryCard({required this.allocated, required this.remaining});

  @override
  Widget build(BuildContext context) {
    final spent = allocated - remaining;
    final pct = allocated > 0 ? (spent / allocated).clamp(0.0, 1.0) : 0.0;
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(color: AppColors.forest, borderRadius: context.corners.br),
      child: allocated <= 0
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('LEFT TO SPEND', style: AppText.kicker(color: AppColors.brass, size: 9, letterSpacing: .2)),
              const SizedBox(height: 10),
              Text('No season budget set yet', style: AppText.serif(size: 26, color: AppColors.cream)),
              const SizedBox(height: 8),
              Text('Set a budget under By parcel to see spending measured against it.',
                  style: AppText.sans(size: 12, color: AppColors.cream.withOpacity(.75), weight: FontWeight.w400)),
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('LEFT TO SPEND', style: AppText.kicker(color: AppColors.brass, size: 9, letterSpacing: .2)),
              const SizedBox(height: 10),
              Text(money(remaining.round()), style: AppText.serif(size: 44, color: AppColors.cream, height: 1)),
              const SizedBox(height: 18),
              BarMeter(pct: pct, color: AppColors.brass, track: AppColors.cream.withOpacity(.14), height: 6),
              const SizedBox(height: 16),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: _figure('Spent · ${(pct * 100).round()}%', money(spent.round()), CrossAxisAlignment.start),
                ),
                Expanded(child: _figure('Season budget', money(allocated.round()), CrossAxisAlignment.end)),
              ]),
            ]),
    );
  }

  Widget _figure(String label, String value, CrossAxisAlignment align) => Column(
        crossAxisAlignment: align,
        children: [
          Text(label.toUpperCase(),
              style: AppText.kicker(color: AppColors.cream.withOpacity(.6), size: 8.5, letterSpacing: .16)),
          const SizedBox(height: 4),
          Text(value, style: AppText.serif(size: 18, color: AppColors.cream)),
        ],
      );
}

/// A claim waiting for the landowner, decided right here. Tapping the card
/// still opens the full expense with its receipt.
class _ExpenseCard extends StatefulWidget {
  final ExpenseItem expense;
  const _ExpenseCard({super.key, required this.expense});

  @override
  State<_ExpenseCard> createState() => _ExpenseCardState();
}

class _ExpenseCardState extends State<_ExpenseCard> {
  bool _busy = false;

  Future<void> _decide(Future<bool> Function(BuildContext, ExpenseItem) flow) async {
    setState(() => _busy = true);
    await flow(context, widget.expense);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final x = widget.expense;
    return AppCard(
      margin: const EdgeInsets.only(bottom: 12),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ExpenseScreen(expense: x))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const IconTile(Icons.receipt_long_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(x.cat.toUpperCase(), style: AppText.kicker(color: AppColors.brass, size: 8.5, letterSpacing: .18)),
              const SizedBox(height: 4),
              Text(x.title, style: AppText.serif(size: 20, height: 1.25)),
              const SizedBox(height: 4),
              Text('${x.mgr} — ${x.date}',
                  style: AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w400)),
              if (x.dup) ...[
                const SizedBox(height: 8),
                const SoftPill('Possible duplicate',
                    background: AppColors.clayWash, foreground: AppColors.clay, icon: Icons.warning_amber_outlined),
              ],
            ]),
          ),
          const SizedBox(width: 10),
          Text(x.amountStr, style: AppText.serif(size: 19)),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: AppButton.outline('Reject',
                color: AppColors.clay, expand: true, onTap: _busy ? null : () => _decide(rejectExpenseFlow)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: AppButton.primary('Approve',
                expand: true, loading: _busy, onTap: _busy ? null : () => _decide(approveExpenseFlow)),
          ),
        ]),
      ]),
    );
  }
}

/// One parcel's budget: what is spent of it, the bar, and what is left.
class _BudgetRow extends StatelessWidget {
  final BudgetLine line;
  const _BudgetRow({required this.line});

  @override
  Widget build(BuildContext context) {
    final left = line.cap - line.spent;
    return InkWell(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ParcelBudgetScreen(budget: line))),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(line.name,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 13, weight: FontWeight.w700)),
            ),
            Text('PKR ${_short(line.spent)} of ${_short(line.cap)}',
                style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: BarMeter(pct: line.pct / 100, color: line.color)),
            const SizedBox(width: 12),
            Text('${line.pct}%', style: AppText.serif(size: 15, color: line.color)),
          ]),
          const SizedBox(height: 6),
          Text(left >= 0 ? '${_short(left)} left' : '${_short(-left)} over',
              style: AppText.sans(
                  size: 11, color: left >= 0 ? AppColors.moss : AppColors.clay, weight: FontWeight.w600)),
        ]),
      ),
    );
  }
}

/// Approved spending by input: a stacked bar and a two-column legend.
class _SpendBreakdown extends StatelessWidget {
  final List<DonutSlice> slices;
  const _SpendBreakdown({required this.slices});

  @override
  Widget build(BuildContext context) {
    final rows = <List<DonutSlice>>[
      for (var i = 0; i < slices.length; i += 2) slices.sublist(i, i + 2 > slices.length ? slices.length : i + 2),
    ];
    return AppCard(
      child: Column(children: [
        Semantics(
          label: slices.map((s) => '${s.label} ${s.pct}%').join(', '),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 14,
              child: Row(children: [
                for (final s in slices) Expanded(flex: s.pct, child: ColoredBox(color: s.color)),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 14),
        for (final pair in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              for (var i = 0; i < 2; i++) ...[
                if (i > 0) const SizedBox(width: 16),
                Expanded(child: i < pair.length ? _legend(pair[i]) : const SizedBox()),
              ],
            ]),
          ),
      ]),
    );
  }

  Widget _legend(DonutSlice s) => Row(children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: s.color, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 8),
        Expanded(
          child: Text(s.label.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.kicker(color: AppColors.moss, size: 9.5, letterSpacing: .1)),
        ),
        Text('${s.pct}%', style: AppText.serif(size: 15)),
      ]);
}

/// A small square link to a report: gold icon over an uppercase label.
class _ReportTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _ReportTile({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
      child: Column(children: [
        Icon(icon, size: 20, color: AppColors.brass),
        const SizedBox(height: 9),
        Text(label.toUpperCase(),
            textAlign: TextAlign.center,
            style: AppText.kicker(color: AppColors.forest, size: 8.5, letterSpacing: .14)),
      ]),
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
          borderRadius: context.corners.br,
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
