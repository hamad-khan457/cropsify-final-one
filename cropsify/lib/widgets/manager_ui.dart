import 'package:flutter/material.dart';

import '../manager_theme.dart';
import '../models.dart';
import 'common.dart' show styleFor;

/// A [Text] that switches Urdu to the Nastaliq face (a worker's screens) and
/// leaves English exactly as styled. Used for every label these widgets draw.
Text _t(String data,
    {TextStyle? style, int? maxLines, TextOverflow? overflow, TextAlign? textAlign, bool? softWrap}) {
  final s = style ?? MText.body();
  return Text(data,
      style: styleFor(data, s, minUrdu: s.fontSize ?? 14, height: 1.7),
      maxLines: maxLines,
      overflow: overflow,
      textAlign: textAlign,
      softWrap: softWrap);
}

/// Building blocks for the manager screens, one per component on the design
/// canvas's Components sheet. Screens compose these instead of styling boxes
/// by hand, so a change to the look happens here once.

/// Padding for a tab's scrolling list. The shell stops the page above the
/// bottom bar, so the bottom needs only breathing room, not the bar's height.
EdgeInsets mTabPadding(BuildContext context) =>
    const EdgeInsets.fromLTRB(MShape.gutter, 12, MShape.gutter, 24);

/// Padding for a pushed page's scrolling body.
const mPagePadding = EdgeInsets.fromLTRB(MShape.gutter, 4, MShape.gutter, 28);

/// A vertical gap of the design's standard 14 px between stacked cards.
const mGap = SizedBox(height: MShape.gap);

// ── Status colours ─────────────────────────────────────────────────────────

extension TaskStatusTone on TaskStatus {
  MTone get tone => switch (this) {
        TaskStatus.assigned => MTone.neutral,
        TaskStatus.inProgress => MTone.amber,
        TaskStatus.submitted => MTone.slate,
        TaskStatus.pendingReview => MTone.amber,
        TaskStatus.approved || TaskStatus.done => MTone.leaf,
        TaskStatus.rejected => MTone.clay,
      };
}

extension PriorityTone on Priority {
  MTone get tone => switch (this) {
        Priority.high => MTone.clay,
        Priority.medium => MTone.amber,
        Priority.low => MTone.neutral,
      };
}

/// Weather alert severity: watch / warning / severe.
MTone severityTone(String severity) => switch (severity) {
      'severe' => MTone.severeSolid,
      'warning' => MTone.warningSolid,
      _ => MTone.amber,
    };

// ── Card ───────────────────────────────────────────────────────────────────

/// The white, rounded, lifted surface everything sits on.
///
/// [outlined] swaps the shadow for a thin border (list rows, finished tasks);
/// [highlight] draws a coloured border, e.g. an overdue task.
class MCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;
  final double radius;
  final bool outlined;
  final Color? highlight;
  final VoidCallback? onTap;

  const MCard({
    super.key,
    required this.child,
    this.padding = MShape.pad,
    this.color = MColors.card,
    this.radius = MShape.card,
    this.outlined = false,
    this.highlight,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final shape = MShape.r(radius);
    final card = DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: shape,
        border: highlight != null
            ? Border.all(color: highlight!, width: 1.5)
            : outlined
                ? Border.all(color: MColors.cardBorder)
                : null,
        boxShadow: outlined ? null : MShape.shadow,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: shape,
          onTap: onTap,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
    // A tappable card sinks a little under the finger and springs back.
    return onTap == null ? card : _PressScale(child: card);
  }
}

/// Shrinks its child slightly while a finger is down on it, then springs back
/// — the "pressed" feel of a raised card. It only listens; the tap itself is
/// still handled by the card's own InkWell.
class _PressScale extends StatefulWidget {
  final Widget child;
  const _PressScale({required this.child});

  @override
  State<_PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<_PressScale> {
  bool _down = false;

  void _set(bool down) {
    if (_down != down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? .97 : 1,
        duration: Duration(milliseconds: _down ? 90 : 220),
        curve: _down ? Curves.easeOut : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}

/// A rounded square holding an icon, tinted by [tone].
class MIconBadge extends StatelessWidget {
  final IconData icon;
  final MTone tone;
  final double size;
  const MIconBadge(this.icon, {super.key, this.tone = MTone.leaf, this.size = 44});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: tone.bg, borderRadius: MShape.r(size * .32)),
      child: Icon(icon, size: size * .5, color: tone.fg),
    );
  }
}

/// Initials (or any short text) in a circle.
class MAvatar extends StatelessWidget {
  final String initials;
  final MTone tone;
  final double size;

  /// The brass ring used for the signed-in person in the header.
  final bool ring;
  const MAvatar(this.initials, {super.key, this.tone = MTone.leaf, this.size = 44, this.ring = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: ring ? Colors.transparent : tone.bg,
        border: ring ? Border.all(color: MColors.brass, width: 1.5) : null,
      ),
      child: Text(initials,
          style: MText.body(color: ring ? MColors.ink : tone.fg, weight: FontWeight.w600)
              .copyWith(fontSize: size * .32)),
    );
  }
}

// ── Stat tile ──────────────────────────────────────────────────────────────

/// One headline number: icon badge, figure, label and a context line.
/// [noteColor] colours the context line (red for "2 overdue").
class MStatTile extends StatelessWidget {
  final IconData icon;
  final MTone tone;
  final String value;
  final String label;
  final String? note;
  final Color? noteColor;
  final VoidCallback? onTap;

  const MStatTile({
    super.key,
    required this.icon,
    required this.value,
    required this.label,
    this.tone = MTone.leaf,
    this.note,
    this.noteColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // Compact: icon and figure side by side, then the label and note. Labels
    // may wrap on a phone with large text, so nothing here has a fixed height.
    return MCard(
      onTap: onTap,
      radius: MShape.tile,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              MIconBadge(icon, tone: tone, size: 36),
              const SizedBox(width: 10),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: _t(value, style: MText.figure(size: 26), maxLines: 1),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _t(label, style: MText.body(weight: FontWeight.w500).copyWith(fontSize: 14)),
          if (note != null)
            _t(note!, style: MText.pill(color: noteColor ?? MColors.muted, weight: FontWeight.w400)),
        ],
      ),
    );
  }
}

// ── Pills & chips ──────────────────────────────────────────────────────────

/// A small rounded status label. Use the [TaskStatusTone] / [PriorityTone]
/// extensions for task states.
class MPill extends StatelessWidget {
  final String text;
  final MTone tone;
  final IconData? icon;
  const MPill(this.text, {super.key, this.tone = MTone.neutral, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: tone.bg, borderRadius: MShape.r(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: tone.fg),
            const SizedBox(width: 4),
          ],
          // Shortens with "…" when squeezed, rather than overflowing its row.
          Flexible(
            child: _t(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.pill(color: tone.fg)),
          ),
        ],
      ),
    );
  }
}

/// A pickable option: white with a border, filled forest with a tick when
/// [selected], dashed grey when not [enabled].
class MChoiceChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final IconData? icon;

  /// A small colour dot before the label (priority).
  final Color? dot;
  final bool enabled;

  /// Let a long label end in "…" instead of overflowing. Only where the chip
  /// has a bounded width (a dialog, a form column) — never in a horizontal
  /// scroller, where a flexible label has no width to shrink into.
  final bool shrinkLabel;

  const MChoiceChip({
    super.key,
    required this.label,
    required this.selected,
    this.onTap,
    this.icon,
    this.dot,
    this.enabled = true,
    this.shrinkLabel = false,
  });

  @override
  Widget build(BuildContext context) {
    final fg = !enabled
        ? MColors.disabledInk
        : selected
            ? Colors.white
            : MColors.ink;
    final bg = !enabled
        ? MColors.disabledBg
        : selected
            ? MColors.forest
            : MColors.card;
    final shape = StadiumBorder(
      side: BorderSide(color: selected && enabled ? MColors.forest : MColors.line),
    );
    final lead = selected && enabled
        ? Icon(Icons.check, size: 16, color: fg)
        : dot != null
            ? Container(width: 9, height: 9, decoration: BoxDecoration(color: dot, shape: BoxShape.circle))
            : icon != null
                ? Icon(icon, size: 16, color: fg)
                : null;
    return Material(
      color: bg,
      shape: shape,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: enabled ? onTap : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (lead != null) ...[lead, const SizedBox(width: 6)],
                if (shrinkLabel)
                  Flexible(
                    child: _t(label,
                        style: MText.body(color: fg, weight: FontWeight.w500).copyWith(fontSize: 14),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  )
                else
                  _t(label, style: MText.body(color: fg, weight: FontWeight.w500).copyWith(fontSize: 14)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── List row ───────────────────────────────────────────────────────────────

/// An outlined row: leading avatar or icon badge, two lines, trailing pill or amount.
class MListRow extends StatelessWidget {
  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  const MListRow({super.key, required this.title, this.leading, this.subtitle, this.trailing, this.onTap});

  @override
  Widget build(BuildContext context) {
    return MCard(
      outlined: true,
      radius: MShape.tile,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      onTap: onTap,
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 12)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _t(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MText.body(weight: FontWeight.w600)),
                if (subtitle != null)
                  _t(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.secondary()),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 10), trailing!],
        ],
      ),
    );
  }
}

/// A small icon + text pair for meta lines ("North field", "Due 5 Dec").
class MMeta extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color color;
  final FontWeight weight;
  const MMeta(this.icon, this.text, {super.key, this.color = MColors.muted, this.weight = FontWeight.w400});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 6),
        Flexible(
          child: _t(text,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.secondary(color: color, weight: weight)),
        ),
      ],
    );
  }
}

// ── Progress ───────────────────────────────────────────────────────────────

/// An 8 px rounded bar. With [budget] the fill turns amber past 80% and red
/// past 100%, as on the Ledger; otherwise it stays green.
class MProgressBar extends StatelessWidget {
  final double value;
  final bool budget;
  const MProgressBar(this.value, {super.key, this.budget = false});

  Color get _fill {
    if (!budget) return MColors.barGood;
    if (value > 1) return MColors.barOver;
    if (value >= .8) return MColors.barWarn;
    return MColors.barGood;
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: MShape.r(99),
      child: LinearProgressIndicator(
        value: value.clamp(0.0, 1.0),
        minHeight: 8,
        backgroundColor: MColors.track,
        color: _fill,
      ),
    );
  }
}

// ── Banners ────────────────────────────────────────────────────────────────

enum MBannerKind { info, warning, error, offline, success }

/// A one-line notice with an icon, an optional action and an optional close.
class MBanner extends StatelessWidget {
  final MBannerKind kind;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback? onClose;
  final IconData? icon;

  const MBanner(this.text,
      {super.key, this.kind = MBannerKind.info, this.actionLabel, this.onAction, this.onClose, this.icon});

  ({Color bg, Color fg, IconData icon}) get _style => switch (kind) {
        MBannerKind.info => (bg: MColors.slateWash, fg: MColors.slate, icon: Icons.info_outline),
        MBannerKind.warning =>
          (bg: MColors.warnBannerBg, fg: MColors.warnBannerInk, icon: Icons.warning_amber_rounded),
        MBannerKind.error => (bg: MColors.clayWash, fg: MColors.clay, icon: Icons.cancel_outlined),
        MBannerKind.offline => (bg: MColors.neutralWash, fg: MColors.offlineInk, icon: Icons.wifi_off_rounded),
        MBannerKind.success => (bg: MColors.leafWash, fg: MColors.forest, icon: Icons.check_rounded),
      };

  @override
  Widget build(BuildContext context) {
    final s = _style;
    return Container(
      padding: EdgeInsets.fromLTRB(14, 12, onClose != null ? 4 : 14, 12),
      decoration: BoxDecoration(color: s.bg, borderRadius: MShape.r(MShape.field)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon ?? s.icon, size: 18, color: s.fg),
          ),
          const SizedBox(width: 10),
          Expanded(child: _t(text, style: MText.secondary(color: s.fg))),
          if (actionLabel != null)
            InkWell(
              onTap: onAction,
              borderRadius: MShape.r(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: _t(actionLabel!, style: MText.secondary(color: s.fg, weight: FontWeight.w600)),
              ),
            ),
          if (onClose != null)
            SizedBox(
              width: 32,
              height: 32,
              child: IconButton(
                padding: EdgeInsets.zero,
                tooltip: 'Hide',
                onPressed: onClose,
                icon: Icon(Icons.close, size: 16, color: s.fg),
              ),
            ),
        ],
      ),
    );
  }
}

// ── Empty state ────────────────────────────────────────────────────────────

/// Icon in a circle, one line, and up to two actions stacked under it.
class MEmptyState extends StatelessWidget {
  final IconData icon;
  final MTone tone;
  final String message;
  final List<Widget> actions;

  /// A slim one-row version (icon beside the text) for a note inside a busy
  /// screen, where the full centred block would take too much room.
  final bool compact;

  const MEmptyState({
    super.key,
    required this.icon,
    required this.message,
    this.tone = MTone.leaf,
    this.actions = const [],
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: MColors.quiet, borderRadius: MShape.r(MShape.field)),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: tone.bg, shape: BoxShape.circle),
              child: Icon(icon, size: 18, color: tone.fg),
            ),
            const SizedBox(width: 12),
            Expanded(child: _t(message, style: MText.secondary(color: MColors.body))),
          ],
        ),
      );
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(color: MColors.quiet, borderRadius: MShape.r(MShape.empty)),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(color: tone.bg, shape: BoxShape.circle),
            child: Icon(icon, size: 26, color: tone.fg),
          ),
          const SizedBox(height: 10),
          _t(message, textAlign: TextAlign.center, style: MText.body(color: MColors.body)),
          for (final a in actions) ...[const SizedBox(height: 10), a],
        ],
      ),
    );
  }
}

// ── Buttons ────────────────────────────────────────────────────────────────

/// Full-width forest button, 52 px. Shows a spinner while [loading].
class MPrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool loading;
  final Color color;

  /// A compact pill version for empty states and cards (44 px, fully round).
  final bool compact;

  const MPrimaryButton({
    super.key,
    required this.label,
    this.onTap,
    this.icon,
    this.loading = false,
    this.color = MColors.forest,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: loading ? null : onTap,
      style: FilledButton.styleFrom(
        backgroundColor: color,
        disabledBackgroundColor: color.withOpacity(.45),
        disabledForegroundColor: Colors.white,
        minimumSize: Size(compact ? 0 : double.infinity, compact ? 44 : 52),
        padding: EdgeInsets.symmetric(horizontal: compact ? 18 : 18),
        shape: compact
            ? const StadiumBorder()
            : RoundedRectangleBorder(borderRadius: MShape.r(MShape.button)),
      ),
      child: loading
          ? const SizedBox(
              width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)],
                Flexible(child: _t(label, style: MText.button(size: compact ? 14 : 15))),
              ],
            ),
    );
  }
}

/// White button with a thin border, for the second choice next to a primary.
class MSecondaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final Color color;
  final bool compact;

  const MSecondaryButton({
    super.key,
    required this.label,
    this.onTap,
    this.icon,
    this.color = MColors.ink,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        minimumSize: Size(compact ? 0 : double.infinity, compact ? 44 : 52),
        shape: compact
            ? const StadiumBorder()
            : RoundedRectangleBorder(borderRadius: MShape.r(MShape.button)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 20, color: color), const SizedBox(width: 8)],
          Flexible(child: _t(label, style: MText.button(color: color, size: compact ? 14 : 15))),
        ],
      ),
    );
  }
}

/// The floating "+ New task" button: forest, 56 px, 20 px corners, green glow.
class MFab extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  const MFab({super.key, required this.label, required this.onTap, this.icon = Icons.add});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: MShape.r(MShape.tile), boxShadow: MShape.fabShadow),
      child: Material(
        color: MColors.forest,
        borderRadius: MShape.r(MShape.tile),
        child: InkWell(
          borderRadius: MShape.r(MShape.tile),
          onTap: onTap,
          child: SizedBox(
            height: 56,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 22, 0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 22, color: Colors.white),
                  const SizedBox(width: 8),
                  _t(label, style: MText.button()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The action bar pinned to the bottom of a form or detail page: white, a
/// soft upward shadow, the button inset by the gutter and the phone's
/// gesture-bar inset.
class MPinnedBar extends StatelessWidget {
  final Widget child;
  const MPinnedBar({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    // With the keyboard up the gesture-bar inset is already covered.
    final inset = MediaQuery.of(context).viewInsets.bottom > 0 ? 0.0 : MediaQuery.of(context).viewPadding.bottom;
    return Container(
      decoration: const BoxDecoration(
        color: MColors.card,
        borderRadius: BorderRadius.vertical(top: Radius.circular(MShape.card)),
        boxShadow: MShape.sheetShadow,
      ),
      padding: EdgeInsets.fromLTRB(MShape.gutter, 14, MShape.gutter, 20 + inset),
      child: child,
    );
  }
}

// ── Headings ───────────────────────────────────────────────────────────────

/// A tab's heading: a small muted line above a 24 px title.
class MScreenHeading extends StatelessWidget {
  final String? kicker;
  final String title;
  final Widget? trailing;

  /// Overrides the large screen-title style, for a heading that should not
  /// push the content below it off the first screen.
  final TextStyle? titleStyle;
  const MScreenHeading({super.key, required this.title, this.kicker, this.trailing, this.titleStyle});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (kicker != null) _t(kicker!, style: MText.secondary()),
                if (kicker != null) const SizedBox(height: 4),
                _t(title, style: titleStyle ?? MText.screenTitle()),
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// A muted label above a group of cards ("Field tools", "This week").
class MSectionLabel extends StatelessWidget {
  final String text;
  final Widget? trailing;

  /// A highlighted heading: bold dark green with a short accent bar in front.
  final bool strong;
  const MSectionLabel(this.text, {super.key, this.trailing, this.strong = false});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
      child: Row(
        children: [
          if (strong) ...[
            Container(
              width: 4,
              height: 18,
              decoration: BoxDecoration(color: MColors.forest, borderRadius: MShape.r(2)),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: _t(text,
                style: strong
                    ? MText.cardTitle(color: MColors.forest).copyWith(fontWeight: FontWeight.w700)
                    : MText.label()),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// A pushed page's top bar: round back button, 20 px title, optional actions.
class MTopBar extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  final VoidCallback? onBack;
  const MTopBar({super.key, required this.title, this.actions = const [], this.onBack});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(MShape.gutter, 8, MShape.gutter, 8),
      child: Row(
        children: [
          MIconButton(
            icon: Icons.arrow_back_rounded,
            tooltip: 'Back',
            onTap: onBack ?? () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _t(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.pageTitle()),
          ),
          for (final a in actions) ...[const SizedBox(width: 6), a],
        ],
      ),
    );
  }
}

/// A 44 px round white button with an icon, an optional unread dot and an
/// optional tint (the brass AI assistant button).
class MIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final String tooltip;
  final bool badge;
  final MTone? tone;
  const MIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.badge = false,
    this.tone,
  });

  @override
  Widget build(BuildContext context) {
    final bg = tone?.bg ?? MColors.card;
    final fg = tone?.fg ?? MColors.ink;
    return Tooltip(
      message: tooltip,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          DecoratedBox(
            decoration: const BoxDecoration(shape: BoxShape.circle, boxShadow: MShape.iconButtonShadow),
            child: Material(
              color: bg,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: SizedBox(width: 44, height: 44, child: Icon(icon, size: 20, color: fg)),
              ),
            ),
          ),
          if (badge)
            Positioned(
              top: 9,
              right: 10,
              child: Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: MColors.badge,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ── Text field ─────────────────────────────────────────────────────────────

/// Label above, a rounded filled box, and an error line under it in clay.
class MTextField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String? hint;
  final String? error;
  final int lines;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  final bool obscure;

  const MTextField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.error,
    this.lines = 1,
    this.keyboardType,
    this.onChanged,
    this.obscure = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Urdu labels, hints and errors (a worker's screens) switch to the
        // Nastaliq face; English is untouched.
        _t(label, style: styleFor(label, MText.label(color: MColors.ink), minUrdu: 13, height: 1.6)),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          minLines: lines,
          maxLines: lines == 1 ? 1 : lines + 2,
          obscureText: obscure,
          keyboardType: keyboardType,
          onChanged: onChanged,
          textCapitalization: TextCapitalization.sentences,
          style: MText.body(),
          cursorColor: MColors.forest,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: hint == null ? null : styleFor(hint!, MText.body(color: MColors.muted), minUrdu: 14),
            errorText: error,
            errorStyle: error == null ? null : styleFor(error!, MText.pill(color: MColors.clay), minUrdu: 12),
            errorMaxLines: 3,
          ),
        ),
      ],
    );
  }
}

// ── Menu rows ──────────────────────────────────────────────────────────────

/// A settings/menu row: a dark green icon on a leaf-green square, the label,
/// an optional value at the end and a chevron. Pressing it ripples green, and
/// [selected] keeps it highlighted (leaf-green fill, green label) so the
/// section last opened stays marked.
class MMenuRow extends StatelessWidget {
  final IconData icon;
  final Widget label;
  final String? value;
  final TextStyle? valueStyle;
  final bool selected;
  final VoidCallback? onTap;

  /// Replaces the chevron (a switch, a badge).
  final Widget? trailing;

  const MMenuRow({
    super.key,
    required this.icon,
    required this.label,
    this.value,
    this.valueStyle,
    this.selected = false,
    this.onTap,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    // Each row is its own raised card, so a list reads as separate buttons.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: selected ? MColors.leafWash : MColors.card,
        borderRadius: MShape.r(MShape.tile),
        border: Border.all(color: selected ? const Color(0xFFB9D6C0) : MColors.cardBorder),
        boxShadow: MShape.shadow,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: MShape.r(MShape.tile),
          highlightColor: MColors.leafWash,
          splashColor: MColors.forest.withOpacity(.12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: selected ? MColors.forest : MColors.leafWash,
                      borderRadius: MShape.r(12),
                    ),
                    child: Icon(icon, size: 20, color: selected ? Colors.white : MColors.forest),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: DefaultTextStyle.merge(
                      style: TextStyle(color: selected ? MColors.forest : null),
                      child: label,
                    ),
                  ),
                  // The value has a capped width and is not flexible, so the
                  // label takes the rest and every arrow lands at the same
                  // right edge, in one straight line down the list.
                  if (value != null && value!.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 110),
                      child: _t(value!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: valueStyle ?? MText.secondary()),
                    ),
                  ],
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 24,
                    child: trailing ?? const Icon(Icons.chevron_right, size: 22, color: MColors.forest),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A white card holding a list of [MMenuRow]s, optionally under a label.
class MMenuGroup extends StatelessWidget {
  final String? title;
  final List<Widget> rows;
  const MMenuGroup({super.key, this.title, required this.rows});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null) ...[MSectionLabel(title!), const SizedBox(height: 8)],
        // Separate cards with room between them, not one shared box.
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          rows[i],
        ],
      ],
    );
  }
}

// ── Forms ──────────────────────────────────────────────────────────────────

/// A form step: a card headed by a numbered forest circle ("1  What").
class MFormSection extends StatelessWidget {
  final int? number;
  final String title;
  final List<Widget> children;
  final Widget? trailing;
  const MFormSection({super.key, this.number, required this.title, required this.children, this.trailing});

  @override
  Widget build(BuildContext context) {
    return MCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (number != null) ...[
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(color: MColors.forest, shape: BoxShape.circle),
                  child: Text('$number', style: MText.secondary(color: Colors.white, weight: FontWeight.w600)),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(child: _t(title, style: MText.cardTitle())),
              if (trailing != null) trailing!,
            ],
          ),
          const SizedBox(height: 14),
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// A small field label ("Parcel", "Due"), with an optional red asterisk.
class MFieldLabel extends StatelessWidget {
  final String text;
  final bool required;
  const MFieldLabel(this.text, {super.key, this.required = false});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text.rich(TextSpan(
        text: text,
        style: MText.label(color: MColors.body),
        children: [if (required) TextSpan(text: ' *', style: MText.label(color: MColors.clay))],
      )),
    );
  }
}

/// A segmented picker: equal-width options in a pale track, the chosen one
/// raised on white. [colorFor] can tint an option's label (High in clay).
class MSegmented<T> extends StatelessWidget {
  final List<T> options;
  final T value;
  final String Function(T) label;
  final ValueChanged<T> onChanged;
  final Color? Function(T)? colorFor;

  const MSegmented({
    super.key,
    required this.options,
    required this.value,
    required this.label,
    required this.onChanged,
    this.colorFor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: const Color(0xFFF1F5F0), borderRadius: MShape.r(MShape.field)),
      child: Row(
        children: [
          for (var i = 0; i < options.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            Expanded(child: _segment(options[i])),
          ],
        ],
      ),
    );
  }

  Widget _segment(T o) {
    final on = o == value;
    final tint = on ? colorFor?.call(o) : null;
    return Material(
      color: on ? MColors.card : Colors.transparent,
      elevation: on ? 1 : 0,
      shadowColor: const Color(0x3314241A),
      borderRadius: MShape.r(11),
      child: InkWell(
        borderRadius: MShape.r(11),
        onTap: () => onChanged(o),
        child: SizedBox(
          height: 40,
          child: Center(
            child: _t(label(o),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MText.body(
                  color: tint ?? (on ? MColors.ink : MColors.body),
                  weight: on ? FontWeight.w600 : FontWeight.w500,
                ).copyWith(fontSize: 14)),
          ),
        ),
      ),
    );
  }
}

/// A page with a top bar, a scrolling body and an optional action bar pinned
/// at the bottom: the frame every pushed manager page shares.
class MPage extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final List<Widget> actions;
  final Widget? bottom;
  final VoidCallback? onBack;
  final Future<void> Function()? onRefresh;
  final ScrollController? controller;

  const MPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
    this.bottom,
    this.onBack,
    this.onRefresh,
    this.controller,
  });

  @override
  Widget build(BuildContext context) {
    Widget list = ListView(
      controller: controller,
      padding: mPagePadding,
      physics: onRefresh != null ? const AlwaysScrollableScrollPhysics() : null,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) mGap,
          children[i],
        ],
      ],
    );
    if (onRefresh != null) {
      list = RefreshIndicator(onRefresh: onRefresh!, color: MColors.forest, child: list);
    }
    return Scaffold(
      backgroundColor: MColors.page,
      body: SafeArea(
        bottom: bottom == null,
        child: Column(
          children: [
            MTopBar(title: title, actions: actions, onBack: onBack),
            Expanded(child: list),
            // Inside the body, not bottomNavigationBar, so it rides up above
            // the keyboard while a field is being typed in.
            if (bottom != null) MPinnedBar(child: bottom!),
          ],
        ),
      ),
    );
  }
}

// ── Bottom navigation ──────────────────────────────────────────────────────

/// The floating white bar with five tabs; the active one sits in a leaf-green pill.
class MBottomNav extends StatelessWidget {
  final List<(IconData, String)> items;
  final int index;
  final ValueChanged<int> onTap;
  const MBottomNav({super.key, required this.items, required this.index, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewPadding.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 0, 12, 14 + bottom),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: MColors.card,
          borderRadius: MShape.r(MShape.nav),
          boxShadow: MShape.navShadow,
        ),
        child: Row(
          children: List.generate(items.length, (i) {
            final on = i == index;
            // Every icon dark green; the current tab is a solid green pill.
            final color = on ? Colors.white : MColors.forest;
            return Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Material(
                  color: on ? MColors.forest : Colors.transparent,
                  borderRadius: MShape.r(MShape.tile),
                  child: InkWell(
                    borderRadius: MShape.r(MShape.tile),
                    onTap: () => onTap(i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(items[i].$1, size: 22, color: color),
                          const SizedBox(height: 4),
                          // Shrinks a long label ("Managers") to fit inside the
                          // green pill instead of running past its edges.
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: _t(items[i].$2,
                                  maxLines: 1,
                                  softWrap: false,
                                  style: MText.pill(color: color, weight: on ? FontWeight.w600 : FontWeight.w500)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}
