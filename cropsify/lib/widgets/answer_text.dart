import 'package:flutter/material.dart';

/// An assistant answer laid out from its light markdown: `### ` lines become
/// headings, a `**Label:**` that opens a line or bullet becomes a heading over
/// the rest of it, remaining `-`/`*` bullets are drawn with a dot, and
/// `**bold**` inside a line is bold. Nothing else of markdown is shown as
/// raw characters. Plain text (a canned reply, the user's own question) comes
/// out unchanged.
class AnswerText extends StatelessWidget {
  final String text;
  final TextStyle style;
  final TextStyle headingStyle;
  final TextDirection textDirection;

  const AnswerText({
    super.key,
    required this.text,
    required this.style,
    required this.headingStyle,
    required this.textDirection,
  });

  @override
  Widget build(BuildContext context) {
    final blocks = parseAnswer(text);
    final children = <Widget>[];
    for (final (i, b) in blocks.indexed) {
      final prev = i == 0 ? null : blocks[i - 1];
      if (prev != null) {
        children.add(SizedBox(height: b.kind == AnswerBlockKind.heading ? 12 : (b.gapBefore ? 8 : 3)));
      }
      switch (b.kind) {
        case AnswerBlockKind.heading:
          children.add(Text(b.text, textDirection: textDirection, style: headingStyle));
        case AnswerBlockKind.paragraph:
          children.add(Text.rich(_inline(b.text, style), textDirection: textDirection));
        case AnswerBlockKind.bullet:
          children.add(Padding(
            padding: EdgeInsetsDirectional.only(start: 4.0 + 14.0 * b.level),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              textDirection: textDirection,
              children: [
                Text(b.level == 0 ? '•  ' : '◦  ', style: style.copyWith(color: headingStyle.color)),
                Expanded(child: Text.rich(_inline(b.text, style), textDirection: textDirection)),
              ],
            ),
          ));
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children);
  }

  static TextSpan _inline(String s, TextStyle style) {
    final spans = <TextSpan>[];
    var last = 0;
    for (final m in _bold.allMatches(s)) {
      if (m.start > last) spans.add(TextSpan(text: s.substring(last, m.start)));
      spans.add(TextSpan(text: m.group(1), style: const TextStyle(fontWeight: FontWeight.w600)));
      last = m.end;
    }
    if (last < s.length) spans.add(TextSpan(text: s.substring(last)));
    return TextSpan(style: style, children: spans);
  }
}

enum AnswerBlockKind { heading, paragraph, bullet }

class AnswerBlock {
  final AnswerBlockKind kind;
  final String text;
  final int level;

  /// A blank line came before it in the source.
  final bool gapBefore;
  const AnswerBlock(this.kind, this.text, {this.level = 0, this.gapBefore = false});

  @override
  String toString() => '$kind($level): $text';
}

final _bold = RegExp(r'\*\*(.+?)\*\*');
final _hash = RegExp(r'^#{1,6}\s+(.+?)\s*#*$');
final _bullet = RegExp(r'^([ \t]*)[-*•]\s+(.*)$');
// A whole line that is bold: **Steps** / **Conditions:**
final _boldLine = RegExp(r'^\*\*([^*]+?):?\*\*:?$');
// A bold label in front of text: **Sowing time:** 1 Nov ...
final _boldLabel = RegExp(r'^\*\*([^*]{1,60}?):\*\*\s*(.*)$');

/// The blocks [AnswerText] draws. Public for the tests.
List<AnswerBlock> parseAnswer(String text) {
  final out = <AnswerBlock>[];
  var gap = false;
  var labelBullets = false;
  // Zero-width and direction marks a model can put at a line's start would
  // keep "###" from being seen as a heading.
  final clean = text.replaceAll('\r', '').replaceAll(RegExp('[​-‏⁠﻿]'), '');
  for (final raw in clean.split('\n')) {
    if (raw.trim().isEmpty) {
      gap = true;
      continue;
    }
    var line = raw.trimRight();
    var level = 0;
    var bullet = false;
    final b = _bullet.firstMatch(line);
    // `**x**` opens with a star too, but it is bold, not a bullet.
    if (b != null && !line.trimLeft().startsWith('**')) {
      bullet = true;
      level = (b.group(1)!.replaceAll('\t', '  ').length / 2).floor().clamp(0, 3);
      line = b.group(2)!;
    } else {
      line = line.trim();
    }

    void add(AnswerBlock blk) {
      out.add(blk);
      gap = false;
    }

    final h = _hash.firstMatch(line);
    if (h != null) {
      add(AnswerBlock(AnswerBlockKind.heading, h.group(1)!.replaceAll('**', ''), gapBefore: gap));
      continue;
    }
    final bl = _boldLine.firstMatch(line);
    if (bl != null) {
      add(AnswerBlock(AnswerBlockKind.heading, bl.group(1)!.trim(), gapBefore: gap));
      continue;
    }
    final lab = _boldLabel.firstMatch(line);
    if (lab != null && level == 0) {
      if (bullet) labelBullets = true;
      add(AnswerBlock(AnswerBlockKind.heading, lab.group(1)!.trim(), gapBefore: gap));
      final rest = lab.group(2)!.trim();
      if (rest.isNotEmpty) add(AnswerBlock(AnswerBlockKind.paragraph, rest));
      continue;
    }
    add(bullet
        ? AnswerBlock(AnswerBlockKind.bullet, line, level: level, gapBefore: gap)
        : AnswerBlock(AnswerBlockKind.paragraph, line, gapBefore: gap));
  }
  // In the old "- **Label:**" shape the label bullet became a heading, so the
  // bullets nested under it move up a level to sit directly beneath it.
  for (var i = 0; labelBullets && i < out.length; i++) {
    final cur = out[i];
    if (cur.kind == AnswerBlockKind.bullet && cur.level > 0) {
      out[i] = AnswerBlock(AnswerBlockKind.bullet, cur.text, level: cur.level - 1, gapBefore: cur.gapBefore);
    }
  }
  return out;
}
