import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../manager_theme.dart';
import '../../widgets/common.dart' show showToast;
import '../../widgets/manager_ui.dart';
import '../../data/api/app_exception.dart';
import '../budget_editor_screen.dart';
import '../expense_decision.dart';
import '../expense_screen.dart';
import '../parcel_budget_screen.dart';
import '../profit_loss_screen.dart';
import '../vendors_screen.dart';
import '../worker_wages_screen.dart';

/// The ledger (FR7.1-FR7.5).
///
/// The headline figures here were literal constants — `money(1632000)` committed
/// of "PKR 2.4M" at 68% — printed under a signed-in landowner's own account. They
/// now come from `GET /finance/summary`, where allocation and utilisation are
/// derived from approved expenses on the server rather than from any running
/// total a client could drift from.
/// One colour per category, kept stable so a category reads the same wherever
/// it is charted.
Color _categoryColor(String category) => switch (category) {
      'fertiliser' => MColors.barGood,
      'pesticide' => MColors.clay,
      'seed' => MColors.brass,
      'labour' => MColors.slate,
      'irrigation' => const Color(0xFF2B7A78),
      'machinery' => const Color(0xFF6B5B8A),
      'transport' => MColors.barWarn,
      _ => MColors.neutral,
    };

IconData _categoryIcon(String category) => switch (category.toLowerCase()) {
      'fertiliser' || 'fertilizer' => Icons.science_outlined,
      'pesticide' => Icons.bug_report_outlined,
      'seed' => Icons.grass_rounded,
      'labour' || 'labor' => Icons.groups_outlined,
      'irrigation' => Icons.water_drop_outlined,
      'machinery' => Icons.agriculture_outlined,
      'transport' => Icons.local_shipping_outlined,
      _ => Icons.receipt_long_outlined,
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

    void open(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

    return ListView(
      padding: mTabPadding(context),
      children: [
        MScreenHeading(
          kicker: pending.isEmpty ? 'Season 2026 · all settled' : 'Season 2026 · ${pending.length} to approve',
          title: 'Ledger',
        ),
        mGap,
        _SummaryCard(
          allocated: summary?.allocatedPkr ?? 0,
          remaining: summary?.remainingPkr ?? 0,
        ),
        mGap,
        // Reports, one tap away at the top.
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _ReportTile(icon: Icons.query_stats_rounded, label: 'Profit & loss', onTap: () => open(const ProfitLossScreen())),
          const SizedBox(width: 10),
          _ReportTile(icon: Icons.storefront_rounded, label: 'Vendors', onTap: () => open(const VendorsScreen())),
          const SizedBox(width: 10),
          _ReportTile(icon: Icons.groups_rounded, label: 'Workers’ wages', onTap: () => open(const WageRequestsScreen())),
          const SizedBox(width: 10),
          _ReportTile(
            icon: Icons.forward_to_inbox_rounded,
            label: 'Email report',
            onTap: () => showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (_) => const _EmailReportSheet(),
            ),
          ),
        ]),
        mGap,
        MSectionLabel(
          'Needs your approval',
          strong: true,
          trailing: pending.isEmpty ? null : MPill('${pending.length} · ${money(pendingTotal)}', tone: MTone.amber),
        ),
        const SizedBox(height: 8),
        if (pending.isEmpty)
          const MEmptyState(icon: Icons.task_alt_rounded, compact: true, message: 'All settled — no expenses to review.'),
        for (final x in pending) ...[
          _ExpenseCard(key: ValueKey(x.id), expense: x),
          const SizedBox(height: 12),
        ],
        mGap,
        MSectionLabel(
          'By parcel',
          strong: true,
          trailing: MSecondaryButton(
            label: 'Budget',
            icon: Icons.add_rounded,
            color: MColors.forest,
            compact: true,
            onTap: () => open(const BudgetEditorScreen()),
          ),
        ),
        const SizedBox(height: 8),
        if (budgetLines.isEmpty)
          const MEmptyState(
            icon: Icons.account_balance_wallet_outlined,
            compact: true,
            message: 'No budgets yet. Set one per parcel and season to see spending against it.',
          )
        else
          for (final line in budgetLines) ...[
            _BudgetRow(line: line),
            const SizedBox(height: 10),
          ],
        mGap,
        const MSectionLabel('Where the money went', strong: true),
        const SizedBox(height: 8),
        if (slices.isEmpty)
          const MEmptyState(
            icon: Icons.pie_chart_outline_rounded,
            compact: true,
            message: 'Nothing approved yet, so there is no breakdown to show.',
          )
        else
          _SpendBreakdown(slices: slices),
      ],
    );
  }
}

/// What is left of the season's budget, on the dark green card. Every figure is
/// the server's: spent is the allocation less what the server says remains.
class _SummaryCard extends StatelessWidget {
  final double allocated;
  final double remaining;
  const _SummaryCard({required this.allocated, required this.remaining});

  @override
  Widget build(BuildContext context) {
    final spent = allocated - remaining;
    final pct = allocated > 0 ? (spent / allocated).clamp(0.0, 1.0) : 0.0;
    return MCard(
      color: MColors.hero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const MPill('Left to spend', tone: MTone(Color(0x24FFFFFF), Colors.white), icon: Icons.account_balance_wallet_rounded),
          const Spacer(),
          if (allocated > 0)
            Text('${(pct * 100).round()}% used', style: MText.secondary(color: MColors.heroText, weight: FontWeight.w600)),
        ]),
        const SizedBox(height: 12),
        if (allocated <= 0) ...[
          Text('No season budget set yet', style: MText.pageTitle(color: Colors.white)),
          const SizedBox(height: 4),
          Text('Add a budget under By parcel to see spending measured against it.',
              style: MText.secondary(color: MColors.heroText)),
        ] else ...[
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(money(remaining.round()), style: MText.figure(size: 34, color: Colors.white)),
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: MShape.r(999),
            child: LinearProgressIndicator(
              value: pct,
              minHeight: 8,
              backgroundColor: const Color(0x24FFFFFF),
              color: pct > .9 ? const Color(0xFFF2A68F) : const Color(0xFF9FE0B5),
            ),
          ),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: _figure('Spent', money(spent.round()), CrossAxisAlignment.start)),
            Expanded(child: _figure('Season budget', money(allocated.round()), CrossAxisAlignment.end)),
          ]),
        ],
      ]),
    );
  }

  Widget _figure(String label, String value, CrossAxisAlignment align) => Column(
        crossAxisAlignment: align,
        children: [
          Text(label, style: MText.pill(color: MColors.heroText, weight: FontWeight.w400)),
          const SizedBox(height: 2),
          Text(value, style: MText.body(color: Colors.white, weight: FontWeight.w600)),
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
    return MCard(
      highlight: x.dup ? const Color(0xFFE9B9AD) : null,
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ExpenseScreen(expense: x))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          MIconBadge(_categoryIcon(x.cat), tone: MTone.brass),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(x.title, style: MText.cardTitle()),
              const SizedBox(height: 4),
              Wrap(spacing: 12, runSpacing: 4, children: [
                MMeta(Icons.sell_outlined, x.cat),
                MMeta(Icons.person_outline, x.mgr),
                MMeta(Icons.event_outlined, x.date),
              ]),
            ]),
          ),
          const SizedBox(width: 8),
          Text(x.amountStr, style: MText.body(weight: FontWeight.w700).copyWith(fontSize: 16)),
        ]),
        if (x.dup) ...[
          const SizedBox(height: 10),
          const MPill('Possible duplicate', tone: MTone.clay, icon: Icons.warning_amber_rounded),
        ],
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: MSecondaryButton(
                label: 'Reject',
                icon: Icons.close_rounded,
                color: MColors.clay,
                compact: true,
                onTap: _busy ? null : () => _decide(rejectExpenseFlow)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: MPrimaryButton(
                label: 'Approve',
                icon: Icons.check_rounded,
                compact: true,
                loading: _busy,
                onTap: _busy ? null : () => _decide(approveExpenseFlow)),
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
    final over = left < 0;
    return MCard(
      radius: MShape.tile,
      padding: const EdgeInsets.all(14),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ParcelBudgetScreen(budget: line))),
      child: Row(children: [
        MIconBadge(Icons.layers_rounded, tone: over ? MTone.clay : MTone.leaf, size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(line.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 15)),
              ),
              Text('${line.pct}%',
                  style: MText.body(color: over ? MColors.clay : MColors.forest, weight: FontWeight.w700)),
            ]),
            const SizedBox(height: 8),
            MProgressBar(line.pct / 100, budget: true),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                child: Text('PKR ${_short(line.spent)} of ${_short(line.cap)}', style: MText.pill(color: MColors.muted)),
              ),
              Text(over ? '${_short(-left)} over' : '${_short(left)} left',
                  style: MText.pill(color: over ? MColors.clay : MColors.forest, weight: FontWeight.w600)),
            ]),
          ]),
        ),
        const SizedBox(width: 4),
        const Icon(Icons.chevron_right_rounded, color: MColors.forest),
      ]),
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
    return MCard(
      child: Column(children: [
        Semantics(
          label: slices.map((s) => '${s.label} ${s.pct}%').join(', '),
          child: ClipRRect(
            borderRadius: MShape.r(999),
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
            padding: const EdgeInsets.symmetric(vertical: 6),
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
        Container(width: 12, height: 12, decoration: BoxDecoration(color: s.color, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(s.label[0].toUpperCase() + s.label.substring(1),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.secondary(color: MColors.body)),
        ),
        Text('${s.pct}%', style: MText.secondary(color: MColors.ink, weight: FontWeight.w700)),
      ]);
}

/// A report shortcut: a green icon badge over its label.
class _ReportTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _ReportTile({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: MCard(
        radius: MShape.tile,
        onTap: onTap,
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
        child: Column(children: [
          MIconBadge(icon, size: 40),
          const SizedBox(height: 8),
          // Two lines kept for every label, so the three tiles are one height.
          SizedBox(
            height: MediaQuery.textScalerOf(context).scale(13) * 1.3 * 2,
            child: Center(
              child: Text(label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MText.secondary(color: MColors.ink, weight: FontWeight.w600).copyWith(height: 1.3)),
            ),
          ),
        ]),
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

    return Container(
      decoration: const BoxDecoration(
        color: MColors.page,
        borderRadius: BorderRadius.vertical(top: Radius.circular(MShape.card)),
      ),
      padding: const EdgeInsets.fromLTRB(MShape.gutter, 12, MShape.gutter, 20),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(color: MColors.line, borderRadius: MShape.r(2)),
                ),
              ),
              const SizedBox(height: 14),
              Row(children: [
                const MIconBadge(Icons.forward_to_inbox_rounded, size: 40),
                const SizedBox(width: 12),
                Expanded(child: Text('Email me this report', style: MText.pageTitle())),
              ]),
              const SizedBox(height: 8),
              Text('Every expense with its receipt link, and a summary by parcel and category, '
                  'sent to your verified email. CSV opens in Excel; PDF is for printing.',
                  style: MText.secondary()),
              mGap,
              MCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const MFieldLabel('Parcel'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      MChoiceChip(label: 'All parcels', selected: parcelId == null,
                          onTap: () => setState(() => parcelId = null)),
                      ...app.parcelChoices.map((c) => MChoiceChip(
                          label: c.name, selected: parcelId == c.id, onTap: () => setState(() => parcelId = c.id))),
                    ],
                  ),
                  if (seasons.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const MFieldLabel('Season'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        MChoiceChip(label: 'All seasons', selected: season == null,
                            onTap: () => setState(() => season = null)),
                        ...seasons.map((s) =>
                            MChoiceChip(label: s, selected: season == s, onTap: () => setState(() => season = s))),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  const MFieldLabel('Format'),
                  MSegmented<String>(
                    options: const ['csv', 'pdf'],
                    value: format,
                    label: (f) => f.toUpperCase(),
                    onChanged: (f) => setState(() => format = f),
                  ),
                ]),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                MBanner(_error!, kind: MBannerKind.error),
              ],
              mGap,
              MPrimaryButton(
                label: 'Send report',
                icon: Icons.send_rounded,
                loading: _sending,
                onTap: _sending ? null : _send,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
