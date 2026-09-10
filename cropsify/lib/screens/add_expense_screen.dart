import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Records a field expense, or edits one that has not been approved yet.
class AddExpenseScreen extends StatefulWidget {
  final ExpenseItem? expense;
  const AddExpenseScreen({super.key, this.expense});
  @override
  State<AddExpenseScreen> createState() => _AddExpenseScreenState();
}

class _AddExpenseScreenState extends State<AddExpenseScreen> {
  static const cats = ['Fertilizer', 'Fuel', 'Labour', 'Seeds', 'Repairs', 'Other'];

  late final title = TextEditingController(text: widget.expense?.title ?? '');
  late final amount = TextEditingController(
      text: widget.expense == null ? '' : '${widget.expense!.amount}');
  late String cat = widget.expense?.cat ?? cats.first;
  late String parcel = widget.expense?.parcel ?? SampleData.managerParcels.first.name;
  // An edited expense already has its receipt on file.
  late bool receipt = widget.expense != null;

  bool get _editing => widget.expense != null;

  @override
  void dispose() {
    title.dispose();
    amount.dispose();
    super.dispose();
  }

  void _save() {
    if (title.text.trim().isEmpty || amount.text.trim().isEmpty) {
      showToast(context, 'Add a description and amount');
      return;
    }
    if (!receipt) {
      showToast(context, 'A receipt upload is required');
      return;
    }
    final app = context.read<AppState>();
    final value = int.tryParse(amount.text.trim()) ?? widget.expense?.amount ?? 0;
    if (_editing) {
      app.updateMgrExpense(widget.expense!,
          cat: cat, title: title.text.trim(), amount: value, parcel: parcel);
      showToast(context, 'Expense updated');
    } else {
      app.addMgrExpense(ExpenseItem(
        id: 'me${DateTime.now().millisecondsSinceEpoch}',
        cat: cat,
        title: title.text.trim(),
        amount: value,
        mgr: 'You',
        parcel: parcel,
        date: 'Today',
        dup: false,
        status: 'Pending',
      ));
      showToast(context, 'Expense submitted for approval');
    }
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Record expense'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
                children: [
                  const FieldLabel('Category'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: cats.map((c) {
                      final on = cat == c;
                      return InkWell(
                        onTap: () => setState(() => cat = c),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: on ? AppColors.brassWash : Colors.transparent,
                            border: Border.all(color: on ? AppColors.brass : AppColors.line2),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(c,
                              style: AppText.sans(
                                  size: 12,
                                  color: on ? AppColors.brassDeep : AppColors.muted,
                                  weight: FontWeight.w600)),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 22),
                  UnderlineField(label: 'Description', hint: 'e.g. Urea — 5 bags', controller: title),
                  const SizedBox(height: 22),
                  UnderlineField(
                    label: 'Amount (PKR)',
                    hint: '42000',
                    controller: amount,
                    keyboardType: TextInputType.number,
                  ),
                  const SizedBox(height: 22),
                  const FieldLabel('Receipt (required)'),
                  const SizedBox(height: 10),
                  InkWell(
                    onTap: () {
                      setState(() => receipt = true);
                      showToast(context, 'Receipt attached');
                    },
                    child: Container(
                      height: 120,
                      decoration: BoxDecoration(
                        color: receipt ? AppColors.brassWash : AppColors.card,
                        border: Border.all(color: receipt ? AppColors.brass : AppColors.line),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(receipt ? Icons.check : Icons.add_a_photo_outlined,
                              size: 26, color: receipt ? AppColors.brassDeep : AppColors.brass),
                          const SizedBox(height: 8),
                          Text(receipt ? 'Receipt attached' : 'Upload receipt photo',
                              style: AppText.sans(
                                  size: 11.5,
                                  color: receipt ? AppColors.brassDeep : AppColors.faint,
                                  weight: FontWeight.w500)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  PrimaryButton(label: 'Submit for approval', height: 56, onTap: _save),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
