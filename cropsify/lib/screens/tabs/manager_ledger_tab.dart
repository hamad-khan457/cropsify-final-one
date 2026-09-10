import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../add_expense_screen.dart';

class ManagerLedgerTab extends StatelessWidget {
  const ManagerLedgerTab({super.key});

  // Budget envelope this manager is spending against.
  static const _spent = 783000;
  static const _cap = 1260000;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final expenses = app.mgrExpenses;
    const pct = _spent * 100 ~/ _cap;

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        const Kicker('Field expenses', track: .24),
        const SizedBox(height: 9),
        Text('Ledger', style: AppText.serif(size: 31, height: 1.16)),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 22),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('SPENT — ${money(_spent)} OF ${money(_cap)}'.toUpperCase(),
                  style: AppText.kicker(size: 8.5, letterSpacing: .18)),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Expanded(
                    child: ProgressLine(
                      pct: .62,
                      color: AppColors.brass,
                      track: Color(0xFFE7E1D3),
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
