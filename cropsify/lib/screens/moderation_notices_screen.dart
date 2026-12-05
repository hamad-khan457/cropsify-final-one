import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/platform_models.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
// AppText.urdu: notices read in Urdu, which Lexend cannot draw.
import '../theme.dart' show AppText;
import '../widgets/common.dart' show showToast, styleFor;
import '../widgets/manager_ui.dart';

/// Moderation notices (FE-2): each warning or hide on something the user
/// wrote, the moderator's reason, and the one appeal they are allowed.
/// Whether an appeal is still possible is the server's answer, not the app's.
class ModerationNoticesScreen extends StatefulWidget {
  const ModerationNoticesScreen({super.key});

  @override
  State<ModerationNoticesScreen> createState() => _ModerationNoticesScreenState();
}

class _ModerationNoticesScreenState extends State<ModerationNoticesScreen> {
  List<ModerationNotice>? _notices;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await context.read<AppState>().moderationNotices();
      if (mounted) setState(() { _notices = list; _error = null; });
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _appeal(ModerationNotice n) async {
    final l = AppLocalizations.of(context);
    final text = await showDialog<String>(context: context, builder: (_) => _AppealDialog(l: l));
    if (text == null || !mounted) return;
    try {
      await context.read<AppState>().appealModeration(n.id, text);
      if (mounted) showToast(context, l.moderationAppealSent);
      await _load();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.errorFor('text') ?? e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final ur = l.isUrdu;
    final notices = _notices;
    TextStyle text(double size, {Color color = MColors.ink, FontWeight weight = FontWeight.w400}) => ur
        ? AppText.urdu(size: size + 1, color: color, height: 1.8)
        : MText.body(color: color, weight: weight).copyWith(fontSize: size);

    return MPage(
      title: l.moderationNoticesTitle,
      onRefresh: _load,
      children: [
        if (_error != null && notices == null)
          MBanner(_error!, kind: MBannerKind.error, actionLabel: l.settingsTryAgain, onAction: _load)
        else if (notices == null)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(30),
              child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
            ),
          )
        else if (notices.isEmpty)
          MEmptyState(icon: Icons.verified_outlined, message: l.moderationNoticesEmpty)
        else
          for (final n in notices)
            MCard(
              highlight: n.isHide ? const Color(0xFFEBC3B9) : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    MIconBadge(n.isHide ? Icons.visibility_off_outlined : Icons.gavel_outlined,
                        tone: n.isHide ? MTone.clay : MTone.leaf, size: 40),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(n.isHide ? l.moderationHidden : l.moderationWarned,
                          style: text(14, color: n.isHide ? MColors.clay : MColors.forest, weight: FontWeight.w600)),
                    ),
                  ]),
                  if (n.contentText != null && n.contentText!.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: const Color(0xFFF7F8F6), borderRadius: MShape.r(MShape.field)),
                      child: Text('“${n.contentText}”',
                          style: styleFor(n.contentText!, MText.secondary(color: MColors.body))),
                    ),
                  ],
                  if (n.reason != null) ...[
                    const SizedBox(height: 8),
                    Text(n.reason!, style: styleFor(n.reason!, MText.body().copyWith(fontSize: 14))),
                  ],
                  const SizedBox(height: 12),
                  if (n.canAppeal)
                    MSecondaryButton(label: l.moderationAppeal, icon: Icons.reply, compact: true, onTap: () => _appeal(n))
                  else if (n.status == 'appealed' || n.status == 'upheld' || n.status == 'overturned')
                    MPill(
                      switch (n.status) {
                        'appealed' => l.moderationAppealWaiting,
                        'upheld' => l.moderationAppealUpheld,
                        _ => l.moderationAppealOverturned,
                      },
                      tone: n.status == 'overturned' ? MTone.leaf : MTone.neutral,
                    ),
                  if (n.appealNote != null) ...[
                    const SizedBox(height: 6),
                    Text(n.appealNote!, style: styleFor(n.appealNote!, MText.secondary())),
                  ],
                ],
              ),
            ),
      ],
    );
  }
}

class _AppealDialog extends StatefulWidget {
  final AppLocalizations l;
  const _AppealDialog({required this.l});

  @override
  State<_AppealDialog> createState() => _AppealDialogState();
}

class _AppealDialogState extends State<_AppealDialog> {
  final _text = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.l;
    return AlertDialog(
      title: Text(l.moderationAppeal),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.moderationAppealHint),
          const SizedBox(height: 10),
          TextField(
            controller: _text,
            minLines: 2,
            maxLines: 5,
            maxLength: 500,
            decoration: InputDecoration(errorText: _error),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (_text.text.trim().length < 5) {
              setState(() => _error = l.moderationTooShort);
              return;
            }
            Navigator.of(context).pop(_text.text.trim());
          },
          child: Text(l.moderationAppealSend),
        ),
      ],
    );
  }
}
