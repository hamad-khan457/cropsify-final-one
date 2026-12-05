import 'package:flutter/material.dart';

import '../manager_theme.dart';
import '../state/app_state.dart';
import 'manager_ui.dart';

/// Pick one of the landowner's parcels. Built on [ParcelChoice], never on
/// `SampleData` — a sample parcel id is not a UUID the server would accept.
class ParcelChips extends StatelessWidget {
  final List<ParcelChoice> choices;
  final String? selectedId;
  final ValueChanged<String> onSelected;

  const ParcelChips({
    super.key,
    required this.choices,
    required this.selectedId,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final c in choices)
          MChoiceChip(
            label: c.name,
            icon: Icons.layers_outlined,
            selected: c.id == selectedId,
            onTap: () => onSelected(c.id),
          ),
      ],
    );
  }
}

/// A rupee amount in a rounded box, with the `PKR` prefix.
class PkrField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;

  const PkrField({super.key, required this.controller, this.hint = '0'});

  /// The amount typed, commas allowed. Null when blank, unparseable or not
  /// above zero — the caller decides whether blank is acceptable.
  static double? parse(String raw) {
    final v = double.tryParse(raw.trim().replaceAll(',', ''));
    return v != null && v > 0 ? v : null;
  }

  /// `150000.0` → `150000`, for pre-filling a field from a stored amount.
  static String format(double amount) => amount == amount.roundToDouble()
      ? amount.toStringAsFixed(0)
      : amount.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    OutlineInputBorder border(Color c, [double w = 1]) =>
        OutlineInputBorder(borderRadius: MShape.r(MShape.field), borderSide: BorderSide(color: c, width: w));
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: MText.body(weight: FontWeight.w600),
      cursorColor: MColors.forest,
      decoration: InputDecoration(
        prefixText: 'PKR ',
        prefixStyle: MText.body(color: MColors.forest, weight: FontWeight.w600),
        hintText: hint,
        hintStyle: MText.body(color: MColors.muted),
        filled: true,
        fillColor: MColors.field,
        contentPadding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
        border: border(MColors.fieldBorder),
        enabledBorder: border(MColors.fieldBorder),
        focusedBorder: border(MColors.forest, 1.6),
      ),
    );
  }
}

/// The clay message a form shows when the server (or a check) refused it.
class ErrorNotice extends StatelessWidget {
  final String text;
  const ErrorNotice(this.text, {super.key});

  @override
  Widget build(BuildContext context) => MBanner(text, kind: MBannerKind.error);
}

/// Muted helper text under a field label.
class FieldHelp extends StatelessWidget {
  final String text;
  const FieldHelp(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text(text, style: MText.secondary());
}
