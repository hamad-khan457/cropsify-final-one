import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class ExpenseScreen extends StatelessWidget {
  final ExpenseItem expense;
  const ExpenseScreen({super.key, required this.expense});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
              child: Row(children: [
                BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                const SizedBox(width: 14),
                Text('Review expense', style: AppText.serif(size: 22)),
              ]),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 20),
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(0, 14, 0, 6),
                    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                    child: Column(
                      children: [
                        Text(expense.cat.toUpperCase(),
                            style: AppText.kicker(color: AppColors.brass, size: 9, letterSpacing: .2)),
                        const SizedBox(height: 8),
                        Text(expense.amountStr, style: AppText.serif(size: 40, height: 1)),
                        const SizedBox(height: 8),
                        Text(expense.title, style: AppText.sans(size: 13, color: AppColors.muted, weight: FontWeight.w400)),
                      ],
                    ),
                  ),
                  if (expense.dup) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(color: const Color(0xFFF6E9E4), border: Border.all(color: const Color(0xFFE4CFC8))),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.warning_amber_outlined, size: 16, color: AppColors.clay),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Text.rich(TextSpan(
                              style: AppText.sans(size: 12, color: const Color(0xFF7A4A40), weight: FontWeight.w400, height: 1.55),
                              children: const [
                                TextSpan(text: 'Possible duplicate. ', style: TextStyle(fontWeight: FontWeight.w700)),
                                TextSpan(text: 'A similar expense (PKR 96,000, labour) was submitted for Riverside Block six days ago.'),
                              ],
                            )),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  const Kicker('Receipt', size: 9, track: .2),
                  const SizedBox(height: 10),
                  Container(
                    height: 200,
                    decoration: BoxDecoration(color: AppColors.card, border: Border.all(color: AppColors.line)),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.receipt_long_outlined, size: 34, color: AppColors.brass),
                        const SizedBox(height: 8),
                        Text('Tap to zoom receipt', style: AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w400)),
                      ],
                    ),
                  ),
                  Container(
                    margin: const EdgeInsets.only(top: 16),
                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
                    child: Column(
                      children: [
                        _row('Submitted by', expense.mgr),
                        _row('Parcel', expense.parcel),
                        _row('Date', expense.date),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
              child: Row(
                children: [
                  // `flex:1` against `flex:1.5` in the mock.
                  Expanded(
                    flex: 2,
                    child: OutlineActionButton(
                      label: 'Reject',
                      height: 56,
                      fontSize: 10,
                      track: .2,
                      color: AppColors.clay,
                      borderColor: const Color(0xFFE4CFC8),
                      onTap: () {
                        context.read<AppState>().rejectExpense(expense);
                        showToast(context, 'Expense rejected');
                        Navigator.of(context).pop();
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 3,
                    child: PrimaryButton(
                      label: 'Approve expense',
                      height: 56,
                      fontSize: 10,
                      track: .2,
                      onTap: () {
                        context.read<AppState>().approveExpense(expense);
                        showToast(context, 'Expense approved');
                        Navigator.of(context).pop();
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Kicker(label, size: 9.5, track: .16),
          Text(value, style: AppText.serif(size: 16)),
        ],
      ),
    );
  }
}
