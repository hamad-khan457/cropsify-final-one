import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class AddWorkerScreen extends StatefulWidget {
  const AddWorkerScreen({super.key});
  @override
  State<AddWorkerScreen> createState() => _AddWorkerScreenState();
}

class _AddWorkerScreenState extends State<AddWorkerScreen> {
  final name = TextEditingController();
  final wage = TextEditingController();
  String role = 'Field hand';
  static const roles = ['Field hand', 'Irrigation', 'Sprayer', 'Harvest crew'];

  @override
  void dispose() {
    name.dispose();
    wage.dispose();
    super.dispose();
  }

  void _add() {
    if (name.text.trim().isEmpty) {
      showToast(context, 'Enter the worker\'s name');
      return;
    }
    final initials = name.text.trim().split(' ').where((s) => s.isNotEmpty).map((s) => s[0]).take(2).join().toUpperCase();
    context.read<AppState>().addWorker(Worker(
          id: 'w${DateTime.now().millisecondsSinceEpoch}',
          name: name.text.trim(),
          role: role,
          initials: initials,
          rating: 0,
          days: 0,
          wage: int.tryParse(wage.text.trim()) ?? 1400,
          present: false,
          checkIn: '—',
          gps: 'Not checked in',
        ));
    showToast(context, 'Worker added');
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: 'Add worker'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  UnderlineField(label: 'Full name', hint: 'e.g. Imran Shah', controller: name),
                  const SizedBox(height: 24),
                  FieldLabel('Role'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: roles.map((r) {
                      final on = role == r;
                      return InkWell(
                        onTap: () => setState(() => role = r),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: on ? AppColors.forest : Colors.transparent,
                            border: Border.all(color: on ? AppColors.forest : AppColors.line2),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(r, style: AppText.sans(size: 12, color: on ? AppColors.cream : AppColors.ink, weight: FontWeight.w600)),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 24),
                  UnderlineField(label: 'Daily wage (PKR)', hint: '1400', controller: wage, keyboardType: TextInputType.number),
                  const SizedBox(height: 30),
                  PrimaryButton(label: 'Add worker', height: 56, onTap: _add),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
