import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/api/app_exception.dart';
import '../../manager_theme.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../widgets/common.dart' show showToast;
import '../../widgets/manager_ui.dart';
import '../add_expense_screen.dart';
import '../my_pay_screen.dart';

/// An icon and tint per expense category, so a list of claims scans by kind.
(IconData, MTone) _categoryLook(String cat) {
  final c = cat.toLowerCase();
  if (c.contains('fuel') || c.contains('diesel')) return (Icons.local_gas_station_outlined, MTone.brass);
  if (c.contains('fert') || c.contains('seed')) return (Icons.eco_outlined, MTone.leaf);
  if (c.contains('pest') || c.contains('spray')) return (Icons.science_outlined, MTone.clay);
  if (c.contains('labour') || c.contains('labor') || c.contains('wage')) return (Icons.groups_outlined, MTone.slate);
  if (c.contains('repair') || c.contains('equip') || c.contains('machin')) return (Icons.build_outlined, MTone.neutral);
  if (c.contains('water') || c.contains('irrig')) return (Icons.water_drop_outlined, MTone.slate);
  return (Icons.receipt_long_outlined, MTone.brass);
}

MTone _statusTone(String status) => switch (status) {
      'Approved' => MTone.leaf,
      'Pending' => MTone.amber,
      'Rejected' => MTone.clay,
      _ => MTone.neutral,
    };

class ManagerLedgerTab extends StatefulWidget {
  const ManagerLedgerTab({super.key});

  @override
  State<ManagerLedgerTab> createState() => _ManagerLedgerTabState();
}

class _ManagerLedgerTabState extends State<ManagerLedgerTab> {
  // The sample envelope, shown only before sign-in.
  static const _sampleSpent = 783000;
  static const _sampleCap = 1260000;

  /// What the server says is owed to this manager, for the My pay card. Null
  /// until loaded, or when it could not be: the card then just links through.
  int? _owed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadOwed());
  }

  Future<void> _loadOwed() async {
    final app = context.read<AppState>();
    if (!app.isAuthenticated) return;
    try {
      final pay = await app.myPay();
      if (mounted) setState(() => _owed = pay.totalOwedPkr.round());
    } on AppException {
      // The figure is a convenience; My pay itself shows the error.
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final expenses = app.mgrExpenses;

    // Signed in, the envelope is the server's: what the budgets on this
    // manager's parcels allow, and what is left after approved spending.
    final summary = app.financeSummary;
    final cap = summary?.allocatedPkr.round() ?? (app.isAuthenticated ? 0 : _sampleCap);
    final spent = summary == null
        ? (app.isAuthenticated ? 0 : _sampleSpent)
        : (summary.allocatedPkr - summary.remainingPkr).round();
    final pct = cap <= 0 ? 0 : spent * 100 ~/ cap;
    final ratio = cap <= 0 ? 0.0 : spent / cap;
    final budgetTone = ratio > 1
        ? MTone.clay
        : ratio >= .8
            ? MTone.amber
            : MTone.leaf;

    void record() =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AddExpenseScreen()));

    return ListView(
      padding: mTabPadding(context),
      children: [
        const MScreenHeading(kicker: 'Field expenses', title: 'Ledger'),
        mGap,
        // The manager's own salary sits above the parcel's money: it is theirs.
        if (app.isAuthenticated) ...[
          MCard(
            color: MColors.hero,
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MyPayScreen()));
              _loadOwed();
            },
            child: Row(
              children: [
                const MIconBadge(Icons.account_balance_wallet_outlined,
                    tone: MTone(Color(0x24FFFFFF), Colors.white)),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_owed == null ? 'My pay' : 'My pay · owed to you',
                          style: MText.secondary(color: MColors.heroText)),
                      if (_owed != null)
                        Text(money(_owed!), style: MText.figure(size: 22, color: Colors.white)),
                      Text('Salary, payments, what is owed',
                          style: MText.pill(color: MColors.heroText, weight: FontWeight.w400)),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: Colors.white),
              ],
            ),
          ),
          mGap,
        ],
        if (cap <= 0)
          MEmptyState(
            icon: Icons.account_balance_wallet_outlined,
            tone: MTone.brass,
            message: 'No budget set for your parcels. You can still record expenses.',
            actions: [MPrimaryButton(label: 'Record expense', compact: true, onTap: record)],
          )
        else ...[
          MCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('Season budget', style: MText.body(weight: FontWeight.w600))),
                    MPill('$pct% used', tone: budgetTone),
                  ],
                ),
                const SizedBox(height: 12),
                Text('Spent', style: MText.secondary()),
                Text(money(spent), style: MText.figure(size: 28).copyWith(height: 1.2)),
                Text('of ${money(cap)}', style: MText.secondary()),
                const SizedBox(height: 12),
                MProgressBar(ratio, budget: true),
                const SizedBox(height: 10),
                Text(
                  spent > cap ? '${money(spent - cap)} over budget' : '${money(cap - spent)} left',
                  style: MText.secondary(color: spent > cap ? MColors.clay : MColors.muted),
                ),
              ],
            ),
          ),
          mGap,
          MPrimaryButton(label: 'Record expense', icon: Icons.add, onTap: record),
        ],
        if (expenses.isNotEmpty) ...[
          mGap,
          const MSectionLabel('Submitted'),
          const SizedBox(height: 8),
          for (final x in expenses) ...[
            _ExpenseRow(expense: x),
            const SizedBox(height: 10),
          ],
        ],
      ],
    );
  }
}

class _ExpenseRow extends StatelessWidget {
  final ExpenseItem expense;
  const _ExpenseRow({required this.expense});

  @override
  Widget build(BuildContext context) {
    final locked = expense.status == 'Approved';
    final (icon, tone) = _categoryLook(expense.cat);
    final app = context.read<AppState>();

    return MCard(
      radius: MShape.tile,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              MIconBadge(icon, tone: tone, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(expense.title,
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: MText.body(weight: FontWeight.w500)),
                    Text('${expense.cat} · ${expense.date}',
                        style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              // A big amount at large text scales down instead of overflowing a small phone.
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 130),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(expense.amountStr, style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 16)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Divider(height: 1, color: MColors.skeleton),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              children: [
                // The long wording only where no edit/delete buttons share the row.
                // Flexible, so a long status shortens instead of pushing the
                // buttons off the card on a large-text phone.
                Flexible(
                  child: MPill(
                      expense.status == 'Pending' && app.mgrExpensesLive
                          ? 'Pending · awaiting the landowner'
                          : expense.status,
                      tone: _statusTone(expense.status)),
                ),
                const Spacer(),
                if (locked)
                  const Flexible(flex: 2, child: MMeta(Icons.lock_outline, 'Locked — approved'))
                // A real claim is evidence: the server has no edit or delete for
                // it. A wrong one is rejected by the landowner with a reason and
                // filed again, which keeps the trail — so these are for sample
                // claims only.
                else if (!app.mgrExpensesLive) ...[
                  IconButton(
                    tooltip: 'Edit',
                    icon: const Icon(Icons.edit_outlined, size: 20, color: MColors.brassDeep),
                    onPressed: () => Navigator.of(context)
                        .push(MaterialPageRoute(builder: (_) => AddExpenseScreen(expense: expense))),
                  ),
                  IconButton(
                    tooltip: 'Delete',
                    icon: const Icon(Icons.delete_outline, size: 20, color: MColors.clay),
                    onPressed: () {
                      app.deleteMgrExpense(expense);
                      showToast(context, 'Expense deleted');
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
