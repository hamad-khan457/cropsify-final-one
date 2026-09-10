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
  static const roles = ['Field hand', 'Irrigation', 'Sprayer', 'Harvest'];

  final name = TextEditingController();
  final phone = TextEditingController();
  final wage = TextEditingController();
  String role = roles.first;

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    wage.dispose();
    super.dispose();
  }

  void _save() {
    if (name.text.trim().isEmpty) {
      showToast(context, 'Enter the worker’s name');
      return;
    }
    final initials = name.text
        .trim()
        .split(' ')
        .where((s) => s.isNotEmpty)
        .map((s) => s[0])
        .take(2)
        .join()
        .toUpperCase();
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
    showToast(context, 'Worker registered — GPS check-in enabled');
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Register worker'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 26),
                children: [
                  UnderlineField(label: 'Full name', hint: 'e.g. Imran Shah', controller: name),
                  const SizedBox(height: 22),
                  UnderlineField(
                    label: 'Phone',
                    hint: '03xx-xxxxxxx',
                    controller: phone,
                    keyboardType: TextInputType.phone,
                  ),
                  const SizedBox(height: 22),
                  const FieldLabel('Role'),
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
                            color: on ? AppColors.brassWash : Colors.transparent,
                            border: Border.all(color: on ? AppColors.brass : AppColors.line2),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(r,
                              style: AppText.sans(
                                  size: 12,
                                  color: on ? AppColors.brassDeep : AppColors.muted,
                                  weight: FontWeight.w600)),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 22),
                  UnderlineField(
                    label: 'Daily wage (PKR)',
                    hint: '1400',
                    controller: wage,
                    keyboardType: TextInputType.number,
                  ),
                  const SizedBox(height: 22),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 1),
                        child: Icon(Icons.info_outline, size: 15, color: AppColors.brass),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'GPS check-in and check-out will be enabled automatically. Wages calculate from verified attendance.',
                          style: AppText.sans(
                              size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.6),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 30),
                  PrimaryButton(label: 'Register worker', height: 56, onTap: _save),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
