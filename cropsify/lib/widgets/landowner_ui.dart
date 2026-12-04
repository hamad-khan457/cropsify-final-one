import 'package:flutter/material.dart';

import '../manager_theme.dart';
import '../models.dart';

/// Small pieces the landowner screens need on top of `manager_ui.dart`. They
/// live here so the manager's widget file is left exactly as it is.

/// Parcel health as a status pill colour.
extension ParcelStatusTone on ParcelStatus {
  MTone get tone => switch (this) {
        ParcelStatus.healthy => MTone.leaf,
        ParcelStatus.watch => MTone.amber,
        ParcelStatus.stressed => MTone.clay,
      };
}

/// A forest text link for a section label's right end ("View all"), 44 px tall.
class MLinkButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  const MLinkButton({super.key, required this.label, this.onTap, this.icon = Icons.chevron_right});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: MShape.r(8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label, style: MText.secondary(color: MColors.forest, weight: FontWeight.w600)),
              if (icon != null) ...[
                const SizedBox(width: 2),
                Icon(icon, size: 18, color: MColors.forest),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A white rounded search box with a leading magnifier and an optional clear.
class MSearchField extends StatelessWidget {
  final TextEditingController? controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;

  const MSearchField({
    super.key,
    required this.hint,
    this.controller,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      textInputAction: TextInputAction.search,
      style: MText.body(),
      cursorColor: MColors.forest,
      decoration: InputDecoration(
        hintText: hint,
        filled: true,
        fillColor: MColors.card,
        prefixIcon: const Icon(Icons.search, size: 20, color: MColors.muted),
        suffixIcon: onClear == null
            ? null
            : IconButton(
                tooltip: 'Clear',
                onPressed: onClear,
                icon: const Icon(Icons.close, size: 18, color: MColors.muted),
              ),
        enabledBorder: OutlineInputBorder(
          borderRadius: MShape.r(MShape.field),
          borderSide: const BorderSide(color: MColors.cardBorder),
        ),
      ),
    );
  }
}
