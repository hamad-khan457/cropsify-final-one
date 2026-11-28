import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/platform_models.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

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
    TextStyle text(double size, {Color color = AppColors.ink, FontWeight weight = FontWeight.w400}) => ur
        ? AppText.urdu(size: size + 1, color: color, height: 1.8)
        : AppText.sans(size: size, color: color, weight: weight);

    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        backgroundColor: AppColors.paper,
        elevation: 0,
        foregroundColor: AppColors.ink,
        title: Text(l.moderationNoticesTitle, style: ur ? AppText.urdu(size: 18) : AppText.serif(size: 20)),
      ),
      body: _error != null && notices == null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: text(13))))
          : notices == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(22, 8, 22, 30),
                    children: [
                      if (notices.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 40),
                          child: Text(l.moderationNoticesEmpty, style: text(13, color: AppColors.muted)),
                        ),
                      for (final n in notices)
                        Container(
                          margin: const EdgeInsets.only(bottom: 14),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.card,
                            border: Border.all(color: n.isHide ? AppColors.clay : AppColors.line),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(n.isHide ? l.moderationHidden : l.moderationWarned,
                                  style: text(12, color: n.isHide ? AppColors.clay : AppColors.brass, weight: FontWeight.w700)),
                              if (n.contentText != null && n.contentText!.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text('“${n.contentText}”', style: styleFor(n.contentText!, AppText.sans(size: 12.5, color: AppColors.body))),
                              ],
                              if (n.reason != null) ...[
                                const SizedBox(height: 8),
                                Text(n.reason!, style: styleFor(n.reason!, AppText.sans(size: 13))),
                              ],
                              const SizedBox(height: 10),
                              if (n.canAppeal)
                                OutlineActionButton(label: l.moderationAppeal, height: 42, onTap: () => _appeal(n))
                              else
                                Text(
                                  switch (n.status) {
                                    'appealed' => l.moderationAppealWaiting,
                                    'upheld' => l.moderationAppealUpheld,
                                    'overturned' => l.moderationAppealOverturned,
                                    _ => '',
                                  },
                                  style: text(12, color: AppColors.muted, weight: FontWeight.w600),
                                ),
                              if (n.appealNote != null) ...[
                                const SizedBox(height: 4),
                                Text(n.appealNote!, style: styleFor(n.appealNote!, AppText.sans(size: 12, color: AppColors.muted))),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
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
