import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/models/finance_model.dart';
import '../data/models/task_model.dart' show ProofPhoto;
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/proof_photos.dart';
import 'expense_decision.dart';

class ExpenseScreen extends StatelessWidget {
  final ExpenseItem expense;
  const ExpenseScreen({super.key, required this.expense});

  Future<void> _approve(BuildContext context) async {
    if (await approveExpenseFlow(context, expense) && context.mounted) Navigator.of(context).pop();
  }

  Future<void> _reject(BuildContext context) async {
    if (await rejectExpenseFlow(context, expense) && context.mounted) Navigator.of(context).pop();
  }

  /// What the duplicate warning can honestly say: the earlier claim it matches,
  /// when the landowner can see it, or only that one exists.
  static String _duplicateText(AppState app, ExpenseModel? model) {
    final other = model?.duplicateOf == null
        ? null
        : (app.myExpenses ?? const <ExpenseModel>[]).where((e) => e.id == model!.duplicateOf).firstOrNull;
    if (other == null) {
      return 'A claim with a similar amount and category was submitted for this parcel in the past 7 days.';
    }
    final when = other.submittedAt;
    final ago = when == null ? '' : ', ${DateTime.now().difference(when).inDays} day(s) ago';
    return 'A similar expense (PKR ${other.amountPkr.round()}, ${other.category}) was submitted for '
        '${other.parcelName ?? 'this parcel'}$ago by ${other.submittedByName ?? 'the manager'}.';
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final model = app.expenseModelFor(expense);
    // A sample expense (before sign-in) has no server record and stays reviewable.
    final pending = model == null || model.status == 'pending';
    final receiptId = model?.receiptAttachmentId;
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
                      decoration: BoxDecoration(color: const Color(0xFFF6E9E4), border: Border.all(color: const Color(0xFFE4CFC8)), borderRadius: context.corners.br),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.warning_amber_outlined, size: 16, color: AppColors.clay),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Text.rich(TextSpan(
                              style: AppText.sans(size: 12, color: const Color(0xFF7A4A40), weight: FontWeight.w400, height: 1.55),
                              children: [
                                const TextSpan(text: 'Possible duplicate. ', style: TextStyle(fontWeight: FontWeight.w700)),
                                TextSpan(text: _duplicateText(app, model)),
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
                  if (receiptId != null) ...[
                    // The manager's photo of the receipt, fetched behind auth.
                    ProofPhotoTile(photo: ProofPhoto(id: receiptId, createdAt: model?.submittedAt)),
                    const SizedBox(height: 6),
                    Text('Tap the receipt to zoom in',
                        style: AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w400)),
                  ] else
                    Container(
                      height: 120,
                      decoration: BoxDecoration(color: AppColors.card, border: Border.all(color: AppColors.line), borderRadius: context.corners.br),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.receipt_long_outlined, size: 30, color: AppColors.brass),
                          const SizedBox(height: 8),
                          Text(model == null ? 'Sample expense — no receipt photo' : 'No receipt photo on this expense',
                              style: AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w400)),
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
                        if (!pending) _row('Decision', expense.status),
                        if (!pending && (model.reviewNote ?? '').isNotEmpty) _row('Note', model.reviewNote!),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // Decided already: nothing left to approve or reject.
            if (pending)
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
          const SizedBox(width: 16),
          // A review note can be a sentence; it wraps rather than overflowing.
          Flexible(child: Text(value, textAlign: TextAlign.end, style: AppText.serif(size: 16))),
        ],
      ),
    );
  }
}
