import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';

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
      backgroundColor: MColors.card,
      shape: RoundedRectangleBorder(borderRadius: MShape.r(MShape.card)),
      icon: const MIconBadge(Icons.warning_amber_rounded, tone: MTone.clay),
      title: Text('Over budget', style: MText.pageTitle()),
      content: Text(
        'Approving this takes $season to $after% of its budget, past the '
        '$threshold% alert you set.\n\nApprove anyway?',
        style: MText.body(color: MColors.body).copyWith(fontSize: 14),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text('Cancel', style: MText.secondary(color: MColors.muted, weight: FontWeight.w600)),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          style: FilledButton.styleFrom(backgroundColor: MColors.clay, shape: const StadiumBorder()),
          child: Text('Approve anyway', style: MText.button(size: 14)),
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
      backgroundColor: MColors.card,
      shape: RoundedRectangleBorder(borderRadius: MShape.r(MShape.card)),
      icon: const MIconBadge(Icons.cancel_outlined, tone: MTone.clay),
      title: Text('Why is this rejected?', style: MText.pageTitle()),
      content: TextField(
        controller: controller,
        autofocus: true,
        maxLines: 3,
        style: MText.body(),
        cursorColor: MColors.forest,
        decoration: const InputDecoration(hintText: 'The manager sees this and can resubmit.'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text('Cancel', style: MText.secondary(color: MColors.muted, weight: FontWeight.w600)),
        ),
        FilledButton(
          onPressed: () {
            final text = controller.text.trim();
            if (text.isEmpty) return;
            Navigator.of(dialogContext).pop(text);
          },
          style: FilledButton.styleFrom(backgroundColor: MColors.clay, shape: const StadiumBorder()),
          child: Text('Reject', style: MText.button(size: 14)),
        ),
      ],
    ),
  );
}
