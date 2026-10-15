import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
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

  String? parcelId;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    final app = context.read<AppState>();
    if (name.text.trim().isEmpty) {
      showToast(context, 'Enter the worker’s name');
      return;
    }
    if (app.isAuthenticated) {
      await _register(app);
      return;
    }

    // Signed out: the demo's sample roster, which has no server side.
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

  /// Register on the server (FR1.6). The wage is the record their pay is
  /// computed from, so a missing or zero wage is refused, not defaulted.
  Future<void> _register(AppState app) async {
    final pid = parcelId ?? (app.parcelChoices.length == 1 ? app.parcelChoices.first.id : null);
    if (pid == null) {
      setState(() => _error = 'Choose the parcel this worker works on');
      return;
    }
    final dailyWage = double.tryParse(wage.text.trim());
    if (dailyWage == null || dailyWage <= 0) {
      setState(() => _error = 'Enter the daily wage in rupees');
      return;
    }
    // Typed as 03xx-xxxxxxx; the server takes digits only.
    final digits = phone.text.replaceAll(RegExp(r'\D'), '');

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await app.registerWorker(
        parcelId: pid,
        fullName: name.text.trim(),
        dailyWagePkr: dailyWage,
        phone: digits.isEmpty ? null : digits,
        skill: role,
      );
      if (!mounted) return;
      showToast(context, 'Worker registered — GPS check-in enabled');
      Navigator.of(context).maybePop();
    } on AppException catch (e) {
      if (mounted) {
        setState(() => _error = e.errorFor('phone') ?? e.errorFor('dailyWagePkr') ?? e.message);
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not reach the server. Try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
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
                  if (app.isAuthenticated) ...[
                    const SizedBox(height: 22),
                    const FieldLabel('Parcel'),
                    const SizedBox(height: 10),
                    if (app.parcelChoices.isEmpty)
                      Text('No parcels available to you yet.',
                          style: AppText.sans(size: 12, color: AppColors.faint, weight: FontWeight.w400))
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: app.parcelChoices.map((c) {
                          final on = (parcelId ??
                                  (app.parcelChoices.length == 1 ? app.parcelChoices.first.id : null)) ==
                              c.id;
                          return InkWell(
                            onTap: () => setState(() => parcelId = c.id),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: on ? AppColors.brassWash : Colors.transparent,
                                border: Border.all(color: on ? AppColors.brass : AppColors.line2),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Text(c.name,
                                  style: AppText.sans(
                                      size: 12,
                                      color: on ? AppColors.brassDeep : AppColors.muted,
                                      weight: FontWeight.w600)),
                            ),
                          );
                        }).toList(),
                      ),
                  ],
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
                  if (_error != null) ...[
                    const SizedBox(height: 18),
                    Text(_error!, style: AppText.sans(size: 12, color: AppColors.clay, weight: FontWeight.w500)),
                  ],
                  const SizedBox(height: 30),
                  PrimaryButton(
                      label: _saving ? 'Registering…' : 'Register worker',
                      height: 56,
                      onTap: _saving ? null : _save),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
