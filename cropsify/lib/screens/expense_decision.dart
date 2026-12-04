import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Approving and rejecting a claim, shared by the expense screen and the
/// Ledger's inline Approve / Reject buttons. Each returns true once the server
/// has accepted the decision.

/// Approve, honouring the budget gate.
///
/// The server answers 409 BUDGET_THRESHOLD when this approval would push the
/// season past its alert threshold (FR7.4 / ER24), and only proceeds on an
/// explicit confirm. That check lives on the server precisely so a client
/// cannot skip it — so the dialog here has to be shown, not assumed.
Future<bool> approveExpenseFlow(BuildContext context, ExpenseItem expense) async {
  final app = context.read<AppState>();
  try {
    await app.approveExpense(expense);
    if (context.mounted) showToast(context, 'Expense approved');
    return true;
  } on AppException catch (e) {
    if (!context.mounted) return false;

    if (e.code == 'BUDGET_THRESHOLD') {
      final go = await _confirmOverBudget(context, e);
      if (go != true || !context.mounted) return false;
      try {
        await app.approveExpense(expense, confirm: true);
        if (context.mounted) showToast(context, 'Expense approved');
        return true;
      } on AppException catch (e2) {
        if (context.mounted) showToast(context, e2.message);
        return false;
      }
    }
    showToast(context, e.message);
    return false;
  }
}

/// Reject. The server requires a reason (FR7.9) and returns a field error on
/// `reason` without one, so it is asked for here rather than discovered.
Future<bool> rejectExpenseFlow(BuildContext context, ExpenseItem expense) async {
  final reason = await _askReason(context);
  if (reason == null || !context.mounted) return false;

  try {
    await context.read<AppState>().rejectExpense(expense, reason: reason);
    if (context.mounted) showToast(context, 'Expense rejected — manager notified');
    return true;
  } on AppException catch (e) {
    if (context.mounted) showToast(context, e.errorFor('reason') ?? e.message);
    return false;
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
          child: Text('Cancel', style: AppText.kicker(size: 10, color: AppColors.moss, letterSpacing: .16)),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text('APPROVE ANYWAY', style: AppText.kicker(size: 10, color: AppColors.clay, letterSpacing: .16)),
        ),
      ],
    ),
  );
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
          child: Text('Cancel', style: AppText.kicker(size: 10, color: AppColors.moss, letterSpacing: .16)),
        ),
        TextButton(
          onPressed: () {
            final text = controller.text.trim();
            if (text.isEmpty) return;
            Navigator.of(dialogContext).pop(text);
          },
          child: Text('REJECT', style: AppText.kicker(size: 10, color: AppColors.clay, letterSpacing: .16)),
        ),
      ],
    ),
  );
}
