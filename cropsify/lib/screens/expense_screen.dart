import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class ExpenseScreen extends StatelessWidget {
  final ExpenseItem expense;
  const ExpenseScreen({super.key, required this.expense});

  /// Approve, honouring the budget gate.
  ///
  /// The server answers 409 BUDGET_THRESHOLD when this approval would push the
  /// season past its alert threshold (FR7.4 / ER24), and only proceeds on an
  /// explicit confirm. That check lives on the server precisely so a client
  /// cannot skip it — so the dialog here has to be shown, not assumed.
  Future<void> _approve(BuildContext context) async {
    final app = context.read<AppState>();
    try {
      await app.approveExpense(expense);
      if (!context.mounted) return;
      showToast(context, 'Expense approved');
      Navigator.of(context).pop();
    } on AppException catch (e) {
      if (!context.mounted) return;

      if (e.code == 'BUDGET_THRESHOLD') {
        final go = await _confirmOverBudget(context, e);
        if (go != true || !context.mounted) return;
        try {
          await app.approveExpense(expense, confirm: true);
          if (!context.mounted) return;
          showToast(context, 'Expense approved');
          Navigator.of(context).pop();
        } on AppException catch (e2) {
          if (context.mounted) showToast(context, e2.message);
        }
        return;
      }
      showToast(context, e.message);
    }
  }

  /// The warning the SRS asks for, with the figures behind it — "are you sure"
  /// on its own gives the landowner nothing to decide with.
  Future<bool?> _confirmOverBudget(BuildContext context, AppException e) {
    final after = e.details['afterPct'];
    final threshold = e.details['thresholdPct'];
    final season = e.details['season'];

    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.paper,
        title: Text('Over budget', style: AppText.serif(size: 20)),
        content: Text(
          'Approving this takes $season to $after% of its budget, past the '
          '$threshold% alert you set.\n\nApprove anyway?',
          style: AppText.sans(size: 13, height: 1.45, weight: FontWeight.w400),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('Cancel',
                style: AppText.kicker(size: 10, color: AppColors.moss, letterSpacing: .16)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('APPROVE ANYWAY',
                style: AppText.kicker(size: 10, color: AppColors.clay, letterSpacing: .16)),
          ),
        ],
      ),
    );
  }

  /// Reject. The server requires a reason (FR7.9) and returns a field error on
  /// `reason` without one, so it is asked for here rather than discovered.
  Future<void> _reject(BuildContext context) async {
    final reason = await _askReason(context);
    if (reason == null || !context.mounted) return;

    try {
      await context.read<AppState>().rejectExpense(expense, reason: reason);
      if (!context.mounted) return;
      showToast(context, 'Expense rejected — manager notified');
      Navigator.of(context).pop();
    } on AppException catch (e) {
      if (context.mounted) showToast(context, e.errorFor('reason') ?? e.message);
    }
  }

  Future<String?> _askReason(BuildContext context) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.paper,
        title: Text('Why is this rejected?', style: AppText.serif(size: 20)),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          style: AppText.sans(size: 13, weight: FontWeight.w400),
          decoration: const InputDecoration(
            hintText: 'The manager sees this and can resubmit.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text('Cancel',
                style: AppText.kicker(size: 10, color: AppColors.moss, letterSpacing: .16)),
          ),
          TextButton(
            onPressed: () {
              final text = controller.text.trim();
              if (text.isEmpty) return;
              Navigator.of(dialogContext).pop(text);
            },
            child: Text('REJECT',
                style: AppText.kicker(size: 10, color: AppColors.clay, letterSpacing: .16)),
          ),
        ],
      ),
    );
  }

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
                      onTap: () => _reject(context),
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
                      onTap: () => _approve(context),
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
