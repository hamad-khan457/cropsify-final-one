import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../manager_theme.dart';
import '../models.dart';
import 'common.dart' show styleFor, taskStatusIcon;
import 'listen_button.dart';

/// Pieces shared by the worker's screens, in the app's one design. Every
/// string here is the worker's language; Urdu switches to the Nastaliq face
/// with a taller line, English stays in Lexend.

/// [style] for [text]: unchanged for English, Nastaliq for Urdu (never
/// smaller than the Latin size, with room for its tall letters).
TextStyle wStyle(String text, TextStyle style) =>
    styleFor(text, style, minUrdu: style.fontSize ?? 14, height: 1.9);

/// A job's status as an icon, a colour and a word in a pill:
/// Assigned grey, In progress slate, Submitted amber, Done light green,
/// Approved solid green, Rejected red.
class WStatusPill extends StatelessWidget {
  final TaskStatus status;
  const WStatusPill(this.status, {super.key});

  static MTone toneFor(TaskStatus s) => switch (s) {
        TaskStatus.assigned => MTone.neutral,
        TaskStatus.inProgress => MTone.slate,
        TaskStatus.submitted || TaskStatus.pendingReview => MTone.amber,
        TaskStatus.done => MTone.leaf,
        TaskStatus.approved => const MTone(MColors.forest, Colors.white),
        TaskStatus.rejected => MTone.clay,
      };

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tone = toneFor(status);
    final label = taskStatusLabel(l, status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: tone.bg, borderRadius: MShape.r(999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(taskStatusIcon(status), size: 15, color: tone.fg),
        const SizedBox(width: 5),
        Flexible(
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: wStyle(label, MText.pill(color: tone.fg, weight: FontWeight.w600)).copyWith(height: 1.5)),
        ),
      ]),
    );
  }
}

/// A job's priority as a flag and a word: High red, Medium amber, Low grey.
class WPriority extends StatelessWidget {
  final Priority priority;
  const WPriority(this.priority, {super.key});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final (label, color) = switch (priority) {
      Priority.high => (l.priorityHigh, MColors.clay),
      Priority.medium => (l.priorityMedium, MColors.amber),
      Priority.low => (l.priorityLow, MColors.neutral),
    };
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.flag_rounded, size: 16, color: color),
      const SizedBox(width: 3),
      Text(label, style: wStyle(label, MText.pill(color: color, weight: FontWeight.w600)).copyWith(height: 1.5)),
    ]);
  }
}

/// A worker page's title with its Listen pill beside it (FR1.37), in place of
/// a button floating over the content.
class WPageTitle extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String Function() spoken;
  final Color? color;
  const WPageTitle({super.key, required this.title, required this.spoken, this.subtitle, this.color});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: wStyle(title, MText.pageTitle(color: color ?? MColors.ink))),
            if (subtitle != null && subtitle!.isNotEmpty)
              Text(subtitle!, style: wStyle(subtitle!, MText.body(color: MColors.muted).copyWith(fontSize: 14))),
          ]),
        ),
        const SizedBox(width: 10),
        ListenPill(text: spoken),
      ],
    );
  }
}

/// "2 of 3 steps done" and a thin bar, for a real job still being worked on.
class WStepsBar extends StatelessWidget {
  final int done;
  final int total;
  const WStepsBar({super.key, required this.done, required this.total});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final text = l.jobStepsProgress(done.clamp(0, total), total);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(text, style: wStyle(text, MText.pill(color: MColors.muted, weight: FontWeight.w500)).copyWith(height: 1.6)),
      const SizedBox(height: 4),
      ClipRRect(
        borderRadius: MShape.r(999),
        child: LinearProgressIndicator(
          value: total == 0 ? 0 : done.clamp(0, total) / total,
          minHeight: 6,
          backgroundColor: MColors.track,
          color: MColors.barGood,
        ),
      ),
    ]);
  }
}

/// A card-shaped placeholder of soft grey bars that gently pulses, shown
/// while the worker's data is still loading — never "nothing yet" before the
/// server has answered.
class WSkeletonCard extends StatefulWidget {
  final int lines;
  const WSkeletonCard({super.key, this.lines = 2});

  @override
  State<WSkeletonCard> createState() => _WSkeletonCardState();
}

class _WSkeletonCardState extends State<WSkeletonCard> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget bar(double widthFactor, double height) => FractionallySizedBox(
          widthFactor: widthFactor,
          child: Container(
            height: height,
            decoration: BoxDecoration(color: MColors.skeleton, borderRadius: MShape.r(8)),
          ),
        );
    return FadeTransition(
      opacity: Tween<double>(begin: .55, end: 1).animate(_c),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: MColors.card, borderRadius: MShape.r(MShape.tile), boxShadow: MShape.shadow),
        child: Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: MColors.skeleton, borderRadius: MShape.r(MShape.field)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              bar(.7, 14),
              for (var i = 1; i < widget.lines; i++) ...[const SizedBox(height: 8), bar(.45, 12)],
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Two or three placeholder cards with a gap between them.
List<Widget> wSkeletons([int count = 2]) => [
      for (var i = 0; i < count; i++) ...[
        const WSkeletonCard(),
        const SizedBox(height: 10),
      ],
    ];
