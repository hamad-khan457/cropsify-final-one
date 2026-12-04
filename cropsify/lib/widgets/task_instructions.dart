import 'package:flutter/material.dart';

import '../theme.dart';
import 'maps_link.dart';

/// A task's instructions, short first.
///
/// The server writes them one fact per line (`Likely cause: …`, `Location: …`);
/// each line is shown on its own, with a `Label:` in bold. Maps links are taken
/// out of the text, since the Maps button stands for them. The first
/// [collapsedLines] lines show until "Show full instructions" is tapped. The
/// rest is never dropped: the manager has to know what to do.
class TaskInstructions extends StatefulWidget {
  final String text;
  final int collapsedLines;
  const TaskInstructions({super.key, required this.text, this.collapsedLines = 3});

  /// The lines shown, without links or blank lines.
  static List<String> linesOf(String text) => withoutMapsLink(text)
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();

  @override
  State<TaskInstructions> createState() => _TaskInstructionsState();
}

class _TaskInstructionsState extends State<TaskInstructions> {
  bool _expanded = false;

  /// "Likely cause: fungal" → ("Likely cause", "fungal"). A short label
  /// only, so a sentence that happens to hold a colon is left as it is.
  static final _labelled = RegExp(r'^([A-Z][A-Za-z ]{1,24}):\s+(.+)$');

  @override
  Widget build(BuildContext context) {
    final lines = TaskInstructions.linesOf(widget.text);
    final long = lines.length > widget.collapsedLines || lines.any((l) => l.length > 200);
    final shown = _expanded ? lines : lines.take(widget.collapsedLines).toList();
    final style = AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.55);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in shown)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text.rich(
              switch (_labelled.firstMatch(line)) {
                final m? => TextSpan(children: [
                    TextSpan(
                        text: '${m.group(1)}: ',
                        style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink)),
                    TextSpan(text: m.group(2)),
                  ]),
                null => TextSpan(text: line),
              },
              style: style,
              maxLines: _expanded ? null : 3,
              overflow: _expanded ? null : TextOverflow.ellipsis,
            ),
          ),
        if (long)
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(_expanded ? 'SHOW LESS' : 'SHOW FULL INSTRUCTIONS',
                  style: AppText.kicker(color: AppColors.brassDeep, size: 9, letterSpacing: .16)),
            ),
          ),
      ],
    );
  }
}
