import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../add_expense_screen.dart';
import '../my_pay_screen.dart';

class ManagerLedgerTab extends StatelessWidget {
  const ManagerLedgerTab({super.key});

  // The sample envelope, shown only before sign-in.
  static const _sampleSpent = 783000;
  static const _sampleCap = 1260000;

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

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        const Kicker('Field expenses', track: .24),
        const SizedBox(height: 9),
        Text('Ledger', style: AppText.serif(size: 31, height: 1.16)),
        const SizedBox(height: 18),
        // The manager's own salary sits above the parcel's money: it is theirs.
        if (app.isAuthenticated) ...[
          InkWell(
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MyPayScreen())),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              color: AppColors.forest,
              child: Row(children: [
                const Icon(Icons.account_balance_wallet_outlined, color: AppColors.brass, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('MY PAY — SALARY, PAYMENTS, WHAT IS OWED',
                      style: AppText.kicker(color: AppColors.cream, size: 8.5, letterSpacing: .14)),
                ),
                const Icon(Icons.chevron_right, color: AppColors.brass),
              ]),
            ),
          ),
          const SizedBox(height: 18),
        ],
        Container(
          padding: const EdgeInsets.symmetric(vertical: 22),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                  cap <= 0
                      ? 'NO BUDGET SET FOR YOUR PARCELS'
                      : 'SPENT — ${money(spent)} OF ${money(cap)}'.toUpperCase(),
                  style: AppText.kicker(size: 8.5, letterSpacing: .18)),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: ProgressLine(
                      pct: (pct / 100).clamp(0.0, 1.0),
                      color: AppColors.brass,
                      track: const Color(0xFFE7E1D3),
                      thickness: 2,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Text('$pct%', style: AppText.serif(size: 17, color: AppColors.brass)),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        PrimaryButton(
          label: 'Record expense',
          height: 52,
          track: .22,
          icon: Icons.add,
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AddExpenseScreen())),
        ),
        const SizedBox(height: 24),
        const SectionHeaderRow(title: 'Submitted'),
        ...expenses.map((x) => _ExpenseRow(expense: x)),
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
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(expense.cat.toUpperCase(),
                        style: AppText.kicker(color: AppColors.brass, size: 8.5, letterSpacing: .18)),
                    const SizedBox(height: 5),
                    Text(expense.title, style: AppText.serif(size: 19, height: 1.25)),
                    const SizedBox(height: 6),
                    Text('${expense.status} — ${expense.date}'.toUpperCase(),
                        style: AppText.kicker(
                            color: locked
                                ? AppColors.moss
                                : (expense.status == 'Pending' ? AppColors.amber : AppColors.faint),
                            size: 8.5,
                            letterSpacing: .14)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(expense.amountStr, style: AppText.serif(size: 18)),
            ],
          ),
          const SizedBox(height: 12),
          if (locked)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline, size: 12, color: AppColors.faint),
                const SizedBox(width: 7),
                Text('Locked — approved',
                    style: AppText.kicker(color: AppColors.faint, size: 9, letterSpacing: .16)),
              ],
            )
          // A real claim is evidence: the server has no edit or delete for it.
          // A wrong one is rejected by the landowner with a reason and filed
          // again, which keeps the trail — so these are for sample claims only.
          else if (context.read<AppState>().mgrExpensesLive)
            Text(
                expense.status == 'Pending'
                    ? 'Awaiting the landowner’s decision'
                    : expense.status,
                style: AppText.kicker(color: AppColors.faint, size: 9, letterSpacing: .16))
          else
            Row(
              children: [
                _action(context, Icons.edit_outlined, 'Edit', AppColors.brassDeep, () {
                  Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => AddExpenseScreen(expense: expense)));
                }),
                const SizedBox(width: 20),
                _action(context, Icons.delete_outline, 'Delete', AppColors.clay, () {
                  context.read<AppState>().deleteMgrExpense(expense);
                  showToast(context, 'Expense deleted');
                }),
              ],
            ),
        ],
      ),
    );
  }

  Widget _action(BuildContext context, IconData icon, String label, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 7),
          Text(label.toUpperCase(),
              style: AppText.kicker(color: color, size: 9, letterSpacing: .16)),
        ],
      ),
    );
  }
}
