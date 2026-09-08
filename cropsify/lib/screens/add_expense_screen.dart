import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class AddExpenseScreen extends StatefulWidget {
  const AddExpenseScreen({super.key});
  @override
  State<AddExpenseScreen> createState() => _AddExpenseScreenState();
}

class _AddExpenseScreenState extends State<AddExpenseScreen> {
  final title = TextEditingController();
  final amount = TextEditingController();
  String cat = 'Fertilizer';
  String? parcel;
  static const cats = ['Fertilizer', 'Labour', 'Fuel', 'Repairs', 'Seeds', 'Irrigation'];

  @override
  void dispose() {
    title.dispose();
    amount.dispose();
    super.dispose();
  }

  void _add() {
    if (title.text.trim().isEmpty || amount.text.trim().isEmpty || parcel == null) {
      showToast(context, 'Fill in title, amount and parcel');
      return;
    }
    context.read<AppState>().addMgrExpense(ExpenseItem(
          id: 'e${DateTime.now().millisecondsSinceEpoch}',
          cat: cat,
          title: title.text.trim(),
          amount: int.tryParse(amount.text.trim()) ?? 0,
          mgr: 'You',
          parcel: parcel!,
          date: 'Today',
          dup: false,
          status: 'Pending',
        ));
    showToast(context, 'Expense logged');
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: 'Log expense'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  FieldLabel('Category'),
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
                            color: on ? AppColors.forest : Colors.transparent,
                            border: Border.all(color: on ? AppColors.forest : AppColors.line2),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(c, style: AppText.sans(size: 12, color: on ? AppColors.cream : AppColors.ink, weight: FontWeight.w600)),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 22),
                  UnderlineField(label: 'Description', hint: 'e.g. Diesel for tractor', controller: title),
                  const SizedBox(height: 24),
                  UnderlineField(label: 'Amount (PKR)', hint: '18500', controller: amount, keyboardType: TextInputType.number),
                  const SizedBox(height: 24),
                  FieldLabel('Parcel'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: SampleData.parcels.map((p) {
                      final on = parcel == p.name;
                      return InkWell(
                        onTap: () => setState(() => parcel = p.name),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: on ? AppColors.forest : Colors.transparent,
                            border: Border.all(color: on ? AppColors.forest : AppColors.line2),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(p.name, style: AppText.sans(size: 12, color: on ? AppColors.cream : AppColors.ink, weight: FontWeight.w600)),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 22),
                  Kicker('Receipt'),
                  const SizedBox(height: 10),
                  Container(
                    height: 140,
                    decoration: BoxDecoration(color: AppColors.card, border: Border.all(color: AppColors.line)),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.add_a_photo_outlined, size: 28, color: AppColors.brass),
                        const SizedBox(height: 8),
                        Text('Attach receipt photo', style: AppText.sans(size: 11, color: AppColors.faint, weight: FontWeight.w400)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 30),
                  PrimaryButton(label: 'Submit expense', height: 56, onTap: _add),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
