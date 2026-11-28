import 'package:flutter/material.dart';

import '../state/app_state.dart';
import '../theme.dart';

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
          InkWell(
            onTap: () => onSelected(c.id),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: c.id == selectedId
                    ? AppColors.brassWash
                    : Colors.transparent,
                border: Border.all(
                    color:
                        c.id == selectedId ? AppColors.brass : AppColors.line),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(c.name,
                  style: AppText.sans(
                      size: 12,
                      color: c.id == selectedId
                          ? AppColors.brassDeep
                          : AppColors.muted,
                      weight: FontWeight.w600)),
            ),
          ),
      ],
    );
  }
}

/// A rupee amount, boxed, with the `PKR` prefix.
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
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: AppText.sans(size: 14, weight: FontWeight.w400),
      cursorColor: AppColors.brass,
      decoration: InputDecoration(
        prefixText: 'PKR ',
        prefixStyle: AppText.sans(
            size: 14, color: AppColors.muted, weight: FontWeight.w400),
        hintText: hint,
        hintStyle: AppText.sans(
            size: 14, color: AppColors.faint, weight: FontWeight.w400),
        filled: true,
        fillColor: AppColors.card,
        contentPadding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        border: const OutlineInputBorder(
            borderSide: BorderSide(color: AppColors.hair)),
        enabledBorder: const OutlineInputBorder(
            borderSide: BorderSide(color: AppColors.hair)),
        focusedBorder: const OutlineInputBorder(
            borderSide: BorderSide(color: AppColors.brass)),
      ),
    );
  }
}

/// The boxed clay message a form shows when the server (or a check) refused it.
class ErrorNotice extends StatelessWidget {
  final String text;
  const ErrorNotice(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.clayWash,
        border: Border.all(color: AppColors.clay.withOpacity(.35)),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(text,
          style: AppText.sans(
              size: 12,
              color: AppColors.clay,
              weight: FontWeight.w500,
              height: 1.55)),
    );
  }
}

/// Muted helper text under a field label.
class FieldHelp extends StatelessWidget {
  final String text;
  const FieldHelp(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text(text,
      style: AppText.sans(
          size: 11.5,
          color: AppColors.muted,
          weight: FontWeight.w400,
          height: 1.5));
}
