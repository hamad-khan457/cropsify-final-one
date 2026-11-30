import 'dart:io';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models.dart';
import '../theme.dart';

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
    final fg = m.me ? AppColors.cream : (m.failed ? AppColors.clay : AppColors.ink);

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
                color: m.me ? AppColors.forest : AppColors.card,
                border: Border.all(color: m.me ? AppColors.forest : (m.failed ? AppColors.clay : AppColors.line)),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // An attached plant photo (M9 FE-1): the file on this phone, and
                  // what the on-device model read from it.
                  if (m.imagePath != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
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
                              style: AppText.sans(size: 11, color: fg, weight: FontWeight.w600)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                  Text(
                    text,
                    textDirection: urdu ? TextDirection.rtl : TextDirection.ltr,
                    style: urdu
                        ? AppText.urdu(size: 15, color: fg)
                        : AppText.sans(size: 13.5, color: fg, weight: FontWeight.w400, height: 1.55),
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
                    const Icon(Icons.info_outline, size: 13, color: AppColors.brass),
                    const SizedBox(width: 6),
                    Expanded(child: Text(w, style: AppText.sans(size: 10.5, color: AppColors.faint, weight: FontWeight.w400))),
                  ],
                ),
              ),
            if (m.sources.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(l.assistantSources.toUpperCase(), style: AppText.kicker(size: 8.5)),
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
                        side: const BorderSide(color: AppColors.line2),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                      child: Text('${i + 1}. $o',
                          textDirection: ChatMessage(me: false, text: o).isUrduScript ? TextDirection.rtl : TextDirection.ltr,
                          style: AppText.sans(size: 11, color: AppColors.moss, weight: FontWeight.w500)),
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
        backgroundColor: AppColors.paper,
        builder: (_) => Padding(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('[${s.n}]  ${s.country}', style: AppText.kicker(size: 9)),
              const SizedBox(height: 8),
              Text(s.title, style: AppText.serif(size: 18)),
              const SizedBox(height: 6),
              Text([s.publisher, if (s.edition != null) s.edition!, if (s.pages.isNotEmpty) s.pages].join(' · '),
                  style: AppText.sans(size: 12, color: AppColors.moss, weight: FontWeight.w400)),
              if (s.section != null) ...[
                const SizedBox(height: 4),
                Text(s.section!, style: AppText.sans(size: 12, color: AppColors.faint, weight: FontWeight.w400)),
              ],
            ],
          ),
        ),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(border: Border.all(color: AppColors.line2), borderRadius: BorderRadius.circular(3)),
        child: Text('[${s.n}] ${s.title}${s.pages.isEmpty ? '' : ', ${s.pages}'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.sans(size: 10, color: AppColors.moss, weight: FontWeight.w500)),
      ),
    );
  }
}
