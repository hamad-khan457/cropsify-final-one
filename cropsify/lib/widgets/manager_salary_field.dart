import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_pay_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import 'common.dart';
import 'form_fields.dart';

/// The manager's monthly salary when handing over a parcel (assign or invite).
///
/// Pre-filled with what the admin's scale pays for the parcel's measured area.
/// Left at that figure, the salary follows the scale (and moves when the admin
/// changes it); changed, it is the landowner's own figure. [salaryToSend] says
/// which to send.
class ManagerSalaryField extends StatefulWidget {
  final String? parcelId;
  final TextEditingController controller;

  const ManagerSalaryField({super.key, required this.parcelId, required this.controller});

  /// What to send as `monthlySalaryPkr`: null to let the server use the scale
  /// (blank, or unchanged from the scale's figure), else the typed amount.
  static double? salaryToSend(TextEditingController controller, SalarySuggestion? suggestion) {
    final typed = PkrField.parse(controller.text);
    if (typed == null) return null;
    if (suggestion?.monthlyPkr != null && typed == suggestion!.monthlyPkr) return null;
    return typed;
  }

  @override
  State<ManagerSalaryField> createState() => ManagerSalaryFieldState();
}

class ManagerSalaryFieldState extends State<ManagerSalaryField> {
  SalarySuggestion? suggestion;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void didUpdateWidget(ManagerSalaryField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.parcelId != widget.parcelId) _load();
  }

  Future<void> _load() async {
    final id = widget.parcelId;
    if (id == null) return;
    setState(() => _loading = true);
    try {
      final s = await context.read<AppState>().salarySuggestion(id);
      if (!mounted || id != widget.parcelId) return;
      setState(() => suggestion = s);
      if (s.monthlyPkr != null) widget.controller.text = PkrField.format(s.monthlyPkr!);
    } on AppException {
      if (mounted) setState(() => suggestion = null);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = suggestion;
    final help = _loading
        ? 'Checking the salary scale…'
        : s?.monthlyPkr != null
            ? 'The admin scale pays ${money(s!.monthlyPkr!.round())} a month for '
                '${s.areaAcres?.toStringAsFixed(1)} acres. Change it if you agreed something else.'
            : '${s?.reason ?? 'No scale salary for this parcel.'} '
                'Leave it blank to set it later from the parcel\'s manager screen.';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const FieldLabel('Monthly salary'),
      const SizedBox(height: 6),
      FieldHelp(help),
      const SizedBox(height: 8),
      PkrField(controller: widget.controller, hint: '45,000'),
    ]);
  }
}

/// Reads the current suggestion of a [ManagerSalaryField] by its key.
extension ManagerSalaryFieldKey on GlobalKey<ManagerSalaryFieldState> {
  SalarySuggestion? get suggestion => currentState?.suggestion;
}
