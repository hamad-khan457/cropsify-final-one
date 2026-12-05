import 'package:flutter/material.dart';

import '../manager_theme.dart' show MColors;
import '../theme.dart';

/// Building blocks for the landowner screens (Ledger, Managers, Manager detail,
/// Tasks, Create task). They read every colour from [AppColors] and the corner
/// radius from `context.corners`, so they follow the theme rather than
/// restating it.
///
/// The full-width [PrimaryButton] and [OutlineActionButton] in `common.dart`
/// are shared with the manager and worker apps and stay as they are; [AppButton]
/// is the compact, landowner-side pair (it can also stretch to fill a row).

/// A boxed surface: card fill, hairline border, the theme's corner radius.
class AppCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color color;
  final Color borderColor;
  final EdgeInsetsGeometry? margin;

  const AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.color = AppColors.card,
    this.borderColor = AppColors.line,
    this.margin,
  });

  @override
  Widget build(BuildContext context) {
    final br = context.corners.br;
    return Container(
      margin: margin,
      decoration: BoxDecoration(color: color, border: Border.all(color: borderColor), borderRadius: br),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: br,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// A status pill: a dot and an uppercase label, both in [color].
class StatusChip extends StatelessWidget {
  final String label;
  final Color color;
  const StatusChip({super.key, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.paper,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 7),
        Text(label.toUpperCase(), style: AppText.kicker(color: color, size: 8.5, letterSpacing: .16)),
      ]),
    );
  }
}

/// A small filled pill — counts, crop tags, badges.
class SoftPill extends StatelessWidget {
  final String label;
  final Color background;
  final Color foreground;
  final IconData? icon;
  const SoftPill(this.label,
      {super.key, this.background = AppColors.brassWash, this.foreground = AppColors.brassDeep, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 12, color: foreground), const SizedBox(width: 6)],
        Text(label.toUpperCase(), style: AppText.kicker(color: foreground, size: 8.5, letterSpacing: .14)),
      ]),
    );
  }
}

/// A section title in the serif face over a 1px ink rule, with an optional
/// trailing action or pill.
class SectionHeader extends StatelessWidget {
  final String title;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  const SectionHeader(this.title,
      {super.key, this.trailing, this.padding = const EdgeInsets.only(top: 28, bottom: 14)});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Container(
        padding: const EdgeInsets.only(bottom: 10),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.ink))),
        child: Row(children: [
          Expanded(child: Text(title, style: AppText.serif(size: 22, height: 1.2))),
          if (trailing != null) trailing!,
        ]),
      ),
    );
  }
}

/// The kicker + serif title that opens a tab ("SEASON 2026" / "Ledger"), with
/// optional actions on the right.
class PageTitle extends StatelessWidget {
  final String kicker;
  final String title;
  final List<Widget> actions;
  const PageTitle({super.key, required this.kicker, required this.title, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(kicker.toUpperCase(), style: AppText.kicker(size: 9, letterSpacing: .24)),
          const SizedBox(height: 9),
          Text(title, style: AppText.serif(size: 31, height: 1.16)),
        ]),
      ),
      for (var i = 0; i < actions.length; i++) ...[if (i > 0) const SizedBox(width: 8), actions[i]],
    ]);
  }
}

/// Underline tabs: the active one is ink with a 1.5px ink rule, the rest faint.
/// Scrolls sideways when the labels do not fit.
class UnderlineTabs extends StatelessWidget {
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;
  const UnderlineTabs({super.key, required this.labels, required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (var i = 0; i < labels.length; i++) ...[
            if (i > 0) const SizedBox(width: 22),
            InkWell(
              onTap: () => onChanged(i),
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                alignment: Alignment.bottomLeft,
                // Overlaps the strip's hairline, as the mock's margin-bottom:-1px does.
                transform: Matrix4.translationValues(0, 1, 0),
                padding: const EdgeInsets.only(bottom: 11),
                decoration: BoxDecoration(
                  border: Border(
                      bottom: BorderSide(color: i == selected ? AppColors.ink : Colors.transparent, width: 1.5)),
                ),
                child: Text(labels[i].toUpperCase(),
                    style: AppText.kicker(
                        color: i == selected ? AppColors.ink : AppColors.faint, size: 9.5, letterSpacing: .16)),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

enum _AppButtonKind { primary, outline, gold }

/// The landowner screens' button: [AppButton.primary] (dark green fill, cream
/// label), [AppButton.outline] (transparent, input-border outline) or
/// [AppButton.gold] (on the dark cards). At least 46px tall; sized to its
/// label unless [expand] fills the row.
class AppButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool expand;
  final bool loading;

  /// Label colour for an outline button (e.g. red for Reject).
  final Color? color;
  final _AppButtonKind _kind;

  const AppButton.primary(this.label,
      {super.key, required this.onTap, this.icon, this.expand = false, this.loading = false})
      : _kind = _AppButtonKind.primary,
        color = null;

  const AppButton.outline(this.label,
      {super.key, required this.onTap, this.icon, this.expand = false, this.loading = false, this.color})
      : _kind = _AppButtonKind.outline;

  const AppButton.gold(this.label,
      {super.key, required this.onTap, this.icon, this.expand = false, this.loading = false})
      : _kind = _AppButtonKind.gold,
        color = null;

  @override
  Widget build(BuildContext context) {
    final (bg, fg, border) = switch (_kind) {
      _AppButtonKind.primary => (AppColors.forest, AppColors.cream, AppColors.forest),
      _AppButtonKind.outline => (Colors.transparent, color ?? AppColors.forest, AppColors.hair),
      _AppButtonKind.gold => (AppColors.brass, AppColors.forest, AppColors.brass),
    };
    final disabled = onTap == null || loading;
    final row = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (loading)
          SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.6, color: fg))
        else if (icon != null)
          Icon(icon, size: 15, color: fg),
        if (loading || icon != null) const SizedBox(width: 9),
        Flexible(
          child: Text(label.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.kicker(color: fg, size: 9.5, letterSpacing: .18)),
        ),
      ],
    );
    return Opacity(
      opacity: onTap == null ? .5 : 1,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(borderRadius: context.corners.br, side: BorderSide(color: border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: disabled ? null : onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Center(widthFactor: expand ? null : 1, child: row),
            ),
          ),
        ),
      ),
    );
  }
}

/// Stars out of five. Read-only with [value]; a picker with [onChanged], where
/// each star is a 44px tap target.
class StarRating extends StatelessWidget {
  final double value;
  final double size;
  final Color color;
  final ValueChanged<int>? onChanged;
  // Dark green, as every rating in the app is drawn.
  const StarRating({super.key, required this.value, this.size = 14, this.color = MColors.forest, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final stars = [
      for (var i = 1; i <= 5; i++)
        Icon(
          value >= i
              ? Icons.star_rounded
              : value >= i - .5
                  ? Icons.star_half_rounded
                  : Icons.star_outline_rounded,
          size: size,
          color: value >= i - .5 ? color : MColors.line,
        ),
    ];
    if (onChanged == null) {
      return Semantics(
        label: '${value.toStringAsFixed(1)} out of 5 stars',
        child: ExcludeSemantics(child: Row(mainAxisSize: MainAxisSize.min, children: stars)),
      );
    }
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < 5; i++)
        Semantics(
          button: true,
          selected: value >= i + 1,
          label: '${i + 1} star${i == 0 ? '' : 's'}',
          child: InkWell(
            onTap: () => onChanged!(i + 1),
            customBorder: const CircleBorder(),
            child: SizedBox(width: 44, height: 44, child: Center(child: ExcludeSemantics(child: stars[i]))),
          ),
        ),
    ]);
  }
}

/// A square gold-wash tile holding an icon (receipts, payments, reports).
class IconTile extends StatelessWidget {
  final IconData icon;
  final double size;
  final Color background;
  final Color color;
  const IconTile(this.icon,
      {super.key, this.size = 40, this.background = AppColors.brassWash, this.color = AppColors.brassDeep});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: background, borderRadius: context.corners.brSmall),
      child: Icon(icon, size: size * .45, color: color),
    );
  }
}

/// A gold icon and a line of muted text (a task's field, a person).
class MetaLine extends StatelessWidget {
  final IconData icon;
  final String text;
  const MetaLine(this.icon, this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Icon(icon, size: 14, color: AppColors.brass),
      const SizedBox(width: 8),
      Expanded(
        child: Text(text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w500)),
      ),
    ]);
  }
}

/// A bar of [pct] (0–1) in [color] on the theme's track.
class BarMeter extends StatelessWidget {
  final double pct;
  final Color color;
  final Color track;
  final double height;
  const BarMeter(
      {super.key, required this.pct, required this.color, this.track = AppColors.track, this.height = 4});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: SizedBox(
        height: height,
        child: Stack(children: [
          Positioned.fill(child: ColoredBox(color: track)),
          FractionallySizedBox(
            widthFactor: pct.clamp(0.0, 1.0),
            heightFactor: 1,
            child: ColoredBox(color: color),
          ),
        ]),
      ),
    );
  }
}

/// A dark numbered circle and a serif title: the header of a grouped form card.
class StepHeader extends StatelessWidget {
  final int number;
  final String title;
  const StepHeader({super.key, required this.number, required this.title});

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Container(
        width: 26,
        height: 26,
        alignment: Alignment.center,
        decoration: const BoxDecoration(color: AppColors.forest, shape: BoxShape.circle),
        child: Text('$number', style: AppText.sans(size: 12, color: AppColors.cream, weight: FontWeight.w700)),
      ),
      const SizedBox(width: 12),
      Flexible(child: Text(title, style: AppText.serif(size: 20))),
    ]);
  }
}

/// Initials in a coloured circle, for a person with no photo.
class InitialsAvatar extends StatelessWidget {
  final String name;
  final double size;
  final Color background;
  const InitialsAvatar(this.name, {super.key, this.size = 46, this.background = AppColors.moss});

  static String initialsOf(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    return (parts.first[0] + (parts.length > 1 ? parts.last[0] : '')).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: background, shape: BoxShape.circle),
      child: Text(initialsOf(name),
          style: AppText.sans(size: size * .33, color: AppColors.cream, weight: FontWeight.w600)),
    );
  }
}
