import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/models/finance_model.dart';
import '../data/models/task_model.dart' show ProofPhoto;
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/manager_ui.dart';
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
    final (statusTone, statusIcon) = switch (expense.status) {
      'Approved' => (MTone.leaf, Icons.check_rounded),
      'Rejected' => (MTone.clay, Icons.close_rounded),
      _ => (MTone.amber, Icons.schedule_rounded),
    };

    return MPage(
      title: 'Review expense',
      bottom: pending
          ? Row(children: [
              Expanded(
                flex: 2,
                child: MSecondaryButton(
                  label: 'Reject',
                  icon: Icons.close_rounded,
                  color: MColors.clay,
                  onTap: () => _reject(context),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: MPrimaryButton(
                  label: 'Approve expense',
                  icon: Icons.check_rounded,
                  onTap: () => _approve(context),
                ),
              ),
            ])
          : null,
      children: [
        // The amount, large, on the green card.
        MCard(
          color: MColors.hero,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Flexible(
                child: MPill(expense.cat,
                    tone: const MTone(Color(0x24FFFFFF), Colors.white), icon: Icons.sell_outlined),
              ),
              const SizedBox(width: 8),
              Flexible(child: MPill(expense.status, tone: statusTone, icon: statusIcon)),
            ]),
            const SizedBox(height: 14),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(expense.amountStr, style: MText.figure(size: 36, color: Colors.white)),
            ),
            const SizedBox(height: 4),
            Text(expense.title, style: MText.body(color: MColors.heroText)),
          ]),
        ),

        if (expense.dup)
          MCard(
            color: MColors.clayWash,
            highlight: const Color(0xFFE9B9AD),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.warning_amber_rounded, size: 22, color: MColors.clay),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Possible duplicate', style: MText.body(color: MColors.clay, weight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(_duplicateText(app, model), style: MText.secondary(color: MColors.severe)),
                ]),
              ),
            ]),
          ),

        MCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const MIconBadge(Icons.receipt_long_rounded, size: 36, tone: MTone.brass),
              const SizedBox(width: 10),
              Expanded(child: Text('Receipt', style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 16))),
            ]),
            const SizedBox(height: 12),
            if (receiptId != null) ...[
              // The manager's photo of the receipt, fetched behind auth.
              ProofPhotoTile(photo: ProofPhoto(id: receiptId, createdAt: model?.submittedAt)),
              const SizedBox(height: 6),
              Text('Tap the receipt to zoom in.', style: MText.secondary()),
            ] else
              Container(
                height: 110,
                width: double.infinity,
                decoration: BoxDecoration(color: MColors.quiet, borderRadius: MShape.r(MShape.field)),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const Icon(Icons.image_not_supported_outlined, size: 28, color: MColors.muted),
                  const SizedBox(height: 6),
                  Text(model == null ? 'Sample expense — no receipt photo' : 'No receipt photo on this expense',
                      style: MText.secondary()),
                ]),
              ),
          ]),
        ),

        MCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: Column(children: [
            _row(Icons.person_outline, 'Submitted by', expense.mgr),
            _row(Icons.layers_outlined, 'Parcel', expense.parcel),
            _row(Icons.event_outlined, 'Date', expense.date, last: pending),
            if (!pending)
              _row(Icons.gavel_rounded, 'Decision', expense.status,
                  last: (model.reviewNote ?? '').isEmpty),
            if (!pending && (model.reviewNote ?? '').isNotEmpty)
              _row(Icons.notes_rounded, 'Note', model.reviewNote!, last: true),
          ]),
        ),
      ],
    );
  }

  Widget _row(IconData icon, String label, String value, {bool last = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: last ? null : const Border(bottom: BorderSide(color: MColors.skeleton)),
      ),
      child: Row(
        children: [
          MIconBadge(icon, size: 34),
          const SizedBox(width: 12),
          Text(label, style: MText.secondary()),
          const SizedBox(width: 16),
          // A review note can be a sentence; it wraps rather than overflowing.
          Expanded(
            child: Text(value, textAlign: TextAlign.end, style: MText.body(weight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}
