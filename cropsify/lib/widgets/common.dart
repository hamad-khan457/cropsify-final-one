import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../models.dart';
import '../theme.dart';

/// Text in Urdu script. The worker app runs in Urdu, and Urdu must not be
/// set in the Latin faces or tracked: letter-spacing pulls Nastaliq's joined
/// letters apart, and upper-casing means nothing to it. The shared widgets
/// below check their text with this and switch to [AppText.urdu].
bool hasUrdu(String text) => RegExp(r'[؀-ۿ]').hasMatch(text);

/// [latin] for English; for Urdu the Nastaliq face at the same colour and
/// weight, never smaller than [minUrdu] (Nastaliq reads small at Latin sizes).
TextStyle styleFor(String text, TextStyle latin, {double minUrdu = 11, double height = 1.9}) {
  if (!hasUrdu(text)) return latin;
  final size = latin.fontSize ?? 14;
  return AppText.urdu(
    size: size < minUrdu ? minUrdu : size,
    color: latin.color ?? AppColors.ink,
    weight: latin.fontWeight ?? FontWeight.w400,
    height: height,
  );
}

/// The small uppercase tracked label used constantly throughout the mock
/// ("ESTATE OVERVIEW", "STEP 1 OF 2", etc).
class Kicker extends StatelessWidget {
  final String text;
  final Color color;
  final double size;

  /// Tracking in `em`, written exactly as the mock does (`letter-spacing:.24em`).
  final double track;
  const Kicker(this.text, {super.key, this.color = AppColors.faint, this.size = 9, this.track = .22});
  @override
  Widget build(BuildContext context) {
    if (hasUrdu(text)) return Text(text, style: styleFor(text, AppText.kicker(color: color, size: size)));
    return Text(text.toUpperCase(), style: AppText.kicker(color: color, size: size, letterSpacing: track));
  }
}

class PrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool loading;
  final Color background;
  final Color foreground;
  final double height;

  /// Tracking in `em`. Filled buttons are .24em in the mock; a handful run .22em.
  final double track;

  /// Label size; 10.5px on full-width buttons, 10px on the paired action rows.
  final double fontSize;

  /// Optional 14px glyph before the label, 11px away from it (mock spacing).
  final IconData? icon;

  const PrimaryButton({
    super.key,
    required this.label,
    required this.onTap,
    this.loading = false,
    this.background = AppColors.forest,
    this.foreground = AppColors.cream,
    this.height = 56,
    this.track = .24,
    this.fontSize = 10.5,
    this.icon,
  });
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: height,
      child: Material(
        color: background,
        borderRadius: context.corners.br,
        child: InkWell(
          borderRadius: context.corners.br,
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
                if (!loading && icon != null) ...[
                  Icon(icon, size: 14, color: foreground),
                  const SizedBox(width: 11),
                ],
                hasUrdu(label)
                    ? Text(label,
                        style: styleFor(label, AppText.sans(size: fontSize, color: foreground, weight: FontWeight.w600),
                            minUrdu: 13, height: 1.5))
                    : Text(
                        label.toUpperCase(),
                        style: AppText.sans(size: fontSize, color: foreground, weight: FontWeight.w600, letterSpacing: fontSize * track),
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

  /// Tracking in `em`; outline buttons are .22em throughout the mock.
  final double track;

  /// Label size; 10.5px on full-width buttons, 10px on the paired action rows.
  final double fontSize;

  const OutlineActionButton({
    super.key,
    required this.label,
    required this.onTap,
    this.color = AppColors.ink,
    this.borderColor = AppColors.hair,
    this.height = 54,
    this.icon,
    this.track = .22,
    this.fontSize = 10.5,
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
          shape: context.corners.border,
          backgroundColor: Colors.transparent,
          // Material's 24px sides left a half-width button on a phone too
          // narrow for "REQUEST CHANGES".
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[Icon(icon, size: 14, color: color), const SizedBox(width: 11)],
            // A label that still does not fit shrinks a little rather than
            // spilling out of the button.
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: hasUrdu(label)
                    ? Text(label,
                        style: styleFor(label, AppText.sans(size: fontSize, color: color, weight: FontWeight.w600),
                            minUrdu: 13, height: 1.5))
                    : Text(label.toUpperCase(),
                        style: AppText.sans(
                            size: fontSize, color: color, weight: FontWeight.w600, letterSpacing: fontSize * track)),
              ),
            ),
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
          shape: context.corners.border,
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
                Text(title, style: styleFor(title, AppText.serif(size: 22), height: 1.8)),
                if (subtitle != null) ...[
                  const SizedBox(height: 3),
                  Kicker(subtitle!, size: 9, track: .16),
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
    ..showSnackBar(SnackBar(
        content: Center(
            child: Text(message,
                textAlign: TextAlign.center,
                style: hasUrdu(message) ? AppText.urdu(size: 13, color: Colors.white, height: 1.8) : null))));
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

  /// Section headings are serif 22 nearly everywhere; a few run at 20.
  final double titleSize;
  const SectionHeaderRow({super.key, required this.title, this.trailing, this.titleSize = 22});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(bottom: 12),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.ink))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(child: Text(title, style: styleFor(title, AppText.serif(size: titleSize), height: 1.8))),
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
  Widget build(BuildContext context) => hasUrdu(text)
      ? Text(text, style: styleFor(text, AppText.kicker(color: AppColors.label, size: 9.5), minUrdu: 12))
      : Text(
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
          Text(error!,
              style: styleFor(error!, AppText.sans(size: 11.5, color: AppColors.clay, weight: FontWeight.w500),
                  minUrdu: 12)),
        ],
      ],
    );
  }
}

/// `border:1px dashed <color>` — Flutter has no dashed `BoxBorder`, so the rule
/// is stroked by hand around the child's bounds.
class DashedBox extends StatelessWidget {
  final Widget child;
  final Color color;
  final Color? background;
  final EdgeInsets padding;

  /// Corner radius; when null, square in the mock's sharp style and the
  /// theme's radius under soft corners.
  final double? radius;
  const DashedBox({
    super.key,
    required this.child,
    this.color = AppColors.hair,
    this.background,
    this.padding = const EdgeInsets.all(16),
    this.radius,
  });

  @override
  Widget build(BuildContext context) {
    final shape = context.corners;
    final r = radius ?? (shape.isSoft ? shape.radius : 0.0);
    return CustomPaint(
      painter: _DashedBorderPainter(color, r),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(r)),
        child: child,
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  final Color color;
  final double radius;
  _DashedBorderPainter(this.color, this.radius);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(
        Rect.fromLTWH(.5, .5, size.width - 1, size.height - 1),
        Radius.circular(radius),
      ));
    // Chrome's default dash pattern for a 1px rule.
    const dash = 3.0, gap = 3.0;
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, math.min(d + dash, metric.length)), paint);
        d += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) => old.color != color || old.radius != radius;
}


// ── Icons beside every task label (NFR-U4) ───────────────────────────────────
//
// A worker who reads little recognises a job by its picture, so every task
// type and every status carries its own icon next to the words.

/// One icon per status; no two statuses share one.
IconData taskStatusIcon(TaskStatus s) => switch (s) {
      TaskStatus.assigned => Icons.assignment_outlined,
      TaskStatus.inProgress => Icons.timelapse,
      TaskStatus.submitted => Icons.upload_outlined,
      TaskStatus.pendingReview => Icons.hourglass_top,
      TaskStatus.done => Icons.check_circle_outline,
      TaskStatus.approved => Icons.verified_outlined,
      TaskStatus.rejected => Icons.replay,
    };

/// The kind of field work a job is, from words in its title (English or
/// Urdu). Jobs have no type field — a manager writes the title freely — so
/// this reads the title the way the worker would, and falls back to a plain
/// task icon rather than guessing.
const taskTypeIcons = <(List<String>, IconData)>[
  (['irrigat', 'water', 'channel', 'canal', 'پانی', 'آبپاشی', 'نالی'], Icons.water_drop_outlined),
  (['spray', 'pesticide', 'insect', 'اسپرے', 'سپرے', 'کیڑ'], Icons.sanitizer_outlined),
  (['fertili', 'urea', 'dap', 'potash', 'potassium', 'nitrogen', 'کھاد', 'یوریا'], Icons.science_outlined),
  (['harvest', 'pick', 'cut', 'کٹائی', 'چنائی'], Icons.agriculture_outlined),
  (['weed', 'جڑی', 'گوڈی'], Icons.grass_outlined),
  (['sow', 'plant', 'seed', 'بوائی', 'بیج'], Icons.spa_outlined),
  (['repair', 'fix', 'pump', 'tube', 'engine', 'مرمت', 'پمپ', 'ٹیوب'], Icons.build_outlined),
  (['inspect', 'check', 'scout', 'survey', 'investigat', 'معائن', 'جانچ'], Icons.search),
  (['buy', 'bring', 'carry', 'load', 'deliver', 'خرید', 'لائیں'], Icons.local_shipping_outlined),
];

IconData taskTypeIcon(String title) {
  final t = title.toLowerCase();
  for (final (words, icon) in taskTypeIcons) {
    if (words.any(t.contains)) return icon;
  }
  return Icons.task_alt_outlined;
}
