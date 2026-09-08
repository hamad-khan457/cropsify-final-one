import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../add_expense_screen.dart';

class ManagerLedgerTab extends StatelessWidget {
  const ManagerLedgerTab({super.key});
  @override
  Widget build(BuildContext context) {
    final expenses = context.watch<AppState>().mgrExpenses;
    final total = expenses.fold<int>(0, (sum, e) => sum + e.amount);
    final pending = expenses.where((e) => e.status == 'Pending').toList();
    final settled = expenses.where((e) => e.status != 'Pending').toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Kicker('Season 2026'),
                const SizedBox(height: 9),
                Text('My ledger', style: AppText.serif(size: 31, height: 1.16)),
              ],
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AddExpenseScreen())),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFFCFC7B6)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              ),
              child: Text('Log', style: AppText.kicker(color: AppColors.forest, size: 9)),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 22),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('LOGGED THIS SEASON', style: AppText.kicker(size: 8.5)),
              const SizedBox(height: 10),
              Text(money(total), style: AppText.serif(size: 40, color: AppColors.forest, height: 1)),
            ],
          ),
        ),
        const SizedBox(height: 26),
        SectionHeaderRow(title: 'Pending · ${pending.length}'),
        ...pending.map((x) => _row(x)),
        const SizedBox(height: 26),
        const SectionHeaderRow(title: 'Settled'),
        ...settled.map((x) => _row(x)),
      ],
    );
  }

  Widget _row(ExpenseItem x) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(x.cat.toUpperCase(), style: AppText.kicker(color: AppColors.brass, size: 8.5)),
                const SizedBox(height: 5),
                Text(x.title, style: AppText.serif(size: 18, height: 1.24)),
                const SizedBox(height: 3),
                Text('${x.parcel} · ${x.date}', style: AppText.sans(size: 10.5, color: const Color(0xFF9AA095), weight: FontWeight.w400)),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(x.amountStr, style: AppText.serif(size: 17)),
              const SizedBox(height: 4),
              Text(x.status.toUpperCase(), style: AppText.kicker(color: x.status == 'Pending' ? AppColors.amber : AppColors.moss, size: 8)),
            ],
          ),
        ],
      ),
    );
  }
}
