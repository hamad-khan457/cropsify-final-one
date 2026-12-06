import 'dart:io';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models.dart';
import '../manager_theme.dart';
import '../theme.dart' show AppText;
import 'answer_text.dart';

/// One chat bubble, the user's or the assistant's.
///
/// The text runs right-to-left when it is in Urdu script, whatever the app's
/// language: the assistant answers in the language it was asked in. Under an
/// answer: its warnings (the server's, passed on verbatim), the passages it
/// cites (tap for the source and page), and a diagnosis question's choices.
class AssistantBubble extends StatelessWidget {
  final ChatMessage message;
  final double maxWidth;
  final ValueChanged<String>? onOption;

  const AssistantBubble({super.key, required this.message, required this.maxWidth, this.onOption});

  @override
  Widget build(BuildContext context) {
    final m = message;
    if (m.pending && m.text.isEmpty) return const SizedBox.shrink();
    final l = AppLocalizations.of(context);
    final text = m.failed && m.text.isEmpty ? l.assistantOffline : m.text;
    final urdu = ChatMessage(me: m.me, text: text).isUrduScript;
    final fg = m.me ? Colors.white : (m.failed ? MColors.clay : MColors.ink);

    return Align(
      alignment: m.me ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Column(
          crossAxisAlignment: m.me ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: m.me ? MColors.forest : MColors.card,
                border: Border.all(color: m.me ? MColors.forest : (m.failed ? MColors.clay : MColors.line)),
                borderRadius: MShape.r(MShape.field),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // An attached plant photo (M9 FE-1): the file on this phone, and
                  // what the on-device model read from it.
                  if (m.imagePath != null) ...[
                    ClipRRect(
                      borderRadius: MShape.r(10),
                      child: Image.file(File(m.imagePath!), height: 150, fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (m.scanLabel != null) ...[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.eco_outlined, size: 13, color: fg),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(m.scanLabel!,
                              style: MText.body(color: fg, weight: FontWeight.w600).copyWith(fontSize: 12.0)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (m.me || m.failed)
                    Text(
                      text,
                      textDirection: urdu ? TextDirection.rtl : TextDirection.ltr,
                      style: urdu
                          ? AppText.urdu(size: 15, color: fg)
                          : MText.body(color: fg, weight: FontWeight.w400).copyWith(fontSize: 13.5),
                    )
                  else
                    // The answer's "### " sections as headings, not raw markdown.
                    AnswerText(
                      text: text,
                      textDirection: urdu ? TextDirection.rtl : TextDirection.ltr,
                      style: urdu
                          ? AppText.urdu(size: 15, color: fg)
                          : MText.body(color: fg, weight: FontWeight.w400).copyWith(fontSize: 13.5),
                      headingStyle: urdu
                          ? AppText.urdu(size: 16, color: MColors.forest, weight: FontWeight.w700)
                          : MText.body(color: MColors.forest, weight: FontWeight.w700).copyWith(fontSize: 15),
                    ),
                ],
              ),
            ),
            for (final w in m.warnings)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.info_outline, size: 13, color: MColors.forest),
                    const SizedBox(width: 6),
                    Expanded(child: Text(w, style: MText.body(color: MColors.muted, weight: FontWeight.w400).copyWith(fontSize: 11.5))),
                  ],
                ),
              ),
            if (m.sources.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(l.assistantSources, style: MText.pill(color: MColors.muted)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final s in m.sources) _SourceChip(source: s)],
              ),
            ],
            if (m.options.isNotEmpty && onOption != null) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (i, o) in m.options.indexed)
                    OutlinedButton(
                      onPressed: () => onOption!('${i + 1}'),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: MColors.line),
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                      child: Text('${i + 1}. $o',
                          textDirection: ChatMessage(me: false, text: o).isUrduScript ? TextDirection.rtl : TextDirection.ltr,
                          style: MText.body(color: MColors.forest, weight: FontWeight.w500).copyWith(fontSize: 12.0)),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SourceChip extends StatelessWidget {
  final ChatSource source;
  const _SourceChip({required this.source});

  @override
  Widget build(BuildContext context) {
    final s = source;
    return InkWell(
      onTap: () => showModalBottomSheet<void>(
        context: context,
        backgroundColor: MColors.page,
        builder: (_) => Padding(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('[${s.n}]  ${s.country}', style: MText.pill(color: MColors.muted)),
              const SizedBox(height: 8),
              Text(s.title, style: MText.cardTitle()),
              const SizedBox(height: 6),
              Text([s.publisher, if (s.edition != null) s.edition!, if (s.pages.isNotEmpty) s.pages].join(' · '),
                  style: MText.body(color: MColors.forest, weight: FontWeight.w400).copyWith(fontSize: 13.0)),
              if (s.section != null) ...[
                const SizedBox(height: 4),
                Text(s.section!, style: MText.body(color: MColors.muted, weight: FontWeight.w400).copyWith(fontSize: 13.0)),
              ],
            ],
          ),
        ),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(border: Border.all(color: MColors.line), borderRadius: MShape.r(MShape.field)),
        child: Text('[${s.n}] ${s.title}${s.pages.isEmpty ? '' : ', ${s.pages}'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MText.body(color: MColors.forest, weight: FontWeight.w500).copyWith(fontSize: 11.0)),
      ),
    );
  }
}
