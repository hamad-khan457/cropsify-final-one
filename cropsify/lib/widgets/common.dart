import 'package:flutter/material.dart';
import '../theme.dart';

/// The small uppercase tracked label used constantly throughout the mock
/// ("ESTATE OVERVIEW", "STEP 1 OF 2", etc).
class Kicker extends StatelessWidget {
  final String text;
  final Color color;
  final double size;
  const Kicker(this.text, {super.key, this.color = AppColors.faint, this.size = 9});
  @override
  Widget build(BuildContext context) {
    return Text(text.toUpperCase(), style: AppText.kicker(color: color, size: size));
  }
}

class PrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool loading;
  final Color background;
  final Color foreground;
  final double height;
  const PrimaryButton({
    super.key,
    required this.label,
    required this.onTap,
    this.loading = false,
    this.background = AppColors.forest,
    this.foreground = AppColors.cream,
    this.height = 56,
  });
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: height,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(3),
        child: InkWell(
          borderRadius: BorderRadius.circular(3),
          onTap: onTap,
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (loading) ...[
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 1.6, color: foreground.withOpacity(.85)),
                  ),
                  const SizedBox(width: 12),
                ],
                Text(
                  label.toUpperCase(),
                  style: AppText.sans(size: 10.5, color: foreground, weight: FontWeight.w600, letterSpacing: 2.52),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class OutlineActionButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final Color color;
  final Color borderColor;
  final double height;
  final IconData? icon;
  const OutlineActionButton({
    super.key,
    required this.label,
    required this.onTap,
    this.color = AppColors.ink,
    this.borderColor = AppColors.line2,
    this.height = 54,
    this.icon,
  });
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: height,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: borderColor),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
          backgroundColor: Colors.transparent,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[Icon(icon, size: 14, color: color), const SizedBox(width: 10)],
            Text(label.toUpperCase(), style: AppText.sans(size: 10.5, color: color, weight: FontWeight.w600, letterSpacing: 2.52)),
          ],
        ),
      ),
    );
  }
}

class BackSquareButton extends StatelessWidget {
  final VoidCallback? onTap;
  const BackSquareButton({super.key, this.onTap});
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 38,
      height: 38,
      child: OutlinedButton(
        onPressed: onTap ?? () => Navigator.of(context).maybePop(),
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.zero,
          side: const BorderSide(color: AppColors.line2),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
        ),
        child: const Icon(Icons.chevron_left, size: 18, color: AppColors.ink),
      ),
    );
  }
}

/// Header used by every pushed sub-screen: back arrow + serif title.
class SubScreenHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onBack;
  const SubScreenHeader({super.key, required this.title, this.subtitle, this.trailing, this.onBack});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          BackSquareButton(onTap: onBack),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: AppText.serif(size: 22)),
                if (subtitle != null) ...[
                  const SizedBox(height: 3),
                  Kicker(subtitle!),
                ],
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

void showToast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Center(child: Text(message))));
}

class ThinDivider extends StatelessWidget {
  final Color color;
  const ThinDivider({super.key, this.color = AppColors.line});
  @override
  Widget build(BuildContext context) => Container(height: 1, color: color);
}

class ProgressLine extends StatelessWidget {
  final double pct; // 0..1
  final Color color;
  final Color track;
  final double thickness;
  const ProgressLine({super.key, required this.pct, required this.color, this.track = AppColors.line, this.thickness = 1.5});
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      return Stack(
        children: [
          Container(height: thickness, color: track),
          Container(height: thickness, width: c.maxWidth * pct.clamp(0, 1), color: color),
        ],
      );
    });
  }
}

class SectionHeaderRow extends StatelessWidget {
  final String title;
  final Widget? trailing;
  const SectionHeaderRow({super.key, required this.title, this.trailing});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(bottom: 12),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.ink))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(title, style: AppText.serif(size: 22)),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class FieldLabel extends StatelessWidget {
  final String text;
  const FieldLabel(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Text(
        text.toUpperCase(),
        // Field labels in the mock run at 9.5px/600 with .2em tracking.
        style: AppText.kicker(color: AppColors.label, size: 9.5, letterSpacing: .2),
      );
}

class UnderlineField extends StatelessWidget {
  final String? label;
  final String hint;
  final TextEditingController controller;
  final bool obscure;
  final String? error;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  const UnderlineField({
    super.key,
    this.label,
    required this.hint,
    required this.controller,
    this.obscure = false,
    this.error,
    this.keyboardType,
    this.onChanged,
  });
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null) ...[FieldLabel(label!), const SizedBox(height: 8)],
        TextField(
          controller: controller,
          obscureText: obscure,
          keyboardType: keyboardType,
          onChanged: onChanged,
          style: AppText.sans(size: 15, color: AppColors.ink, weight: FontWeight.w400),
          cursorColor: AppColors.brass,
          decoration: InputDecoration(
            isDense: true,
            hintText: hint,
            hintStyle: AppText.sans(size: 15, color: AppColors.faint, weight: FontWeight.w400),
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            border: UnderlineInputBorder(borderSide: BorderSide(color: error != null ? AppColors.clay : const Color(0xFFCFC7B6))),
            enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: error != null ? AppColors.clay : const Color(0xFFCFC7B6))),
            focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: error != null ? AppColors.clay : AppColors.brass)),
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: 7),
          Text(error!, style: AppText.sans(size: 11.5, color: AppColors.clay, weight: FontWeight.w500)),
        ],
      ],
    );
  }
}
