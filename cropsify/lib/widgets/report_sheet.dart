import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../theme.dart' show AppText;
import 'manager_ui.dart';

/// What a report can be about. The server checks the reporter was shown it —
/// the other person in a conversation, anyone shown a photo, the person a
/// rating comment is about — and refuses a report on your own content.
enum ReportTarget {
  message('message'),
  profilePhoto('profile_photo'),
  managerRating('manager_rating'),
  taskComment('task_comment');

  final String apiType;
  const ReportTarget(this.apiType);
}

/// "Report this" (FE-2): pick a reason, optionally say more, send. A moderator
/// decides; nothing is hidden by the report itself.
Future<void> showReportSheet(BuildContext context, {required ReportTarget target, required String entityId}) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x8C101A14),
    isScrollControlled: true,
    builder: (_) => _ReportSheet(target: target, entityId: entityId),
  );
}

class _ReportSheet extends StatefulWidget {
  final ReportTarget target;
  final String entityId;
  const _ReportSheet({required this.target, required this.entityId});

  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> {
  final _details = TextEditingController();
  int _reason = 0;
  bool _sending = false;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _send(List<String> reasons) async {
    final l = AppLocalizations.of(context);
    final app = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    // The chosen reason is sent in English whatever the screen shows: the
    // moderator reads it in the panel. The worker's own words go as written.
    const english = ['Abusive or insulting', 'Threatening', 'Spam or a scam', 'Something else'];
    final extra = _details.text.trim();
    final reason = extra.isEmpty ? english[_reason] : '${english[_reason]}: $extra';

    setState(() => _sending = true);
    try {
      final already = await app.reportContent(
          entityType: widget.target.apiType, entityId: widget.entityId, reason: reason);
      navigator.pop();
      messenger.showSnackBar(SnackBar(content: Text(already ? l.reportAlready : l.reportSent)));
    } on AppException catch (e) {
      if (mounted) setState(() => _sending = false);
      messenger.showSnackBar(SnackBar(content: Text(e.errorFor('entityId') ?? e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final ur = l.isUrdu;
    final title = switch (widget.target) {
      ReportTarget.message => l.reportMessageTitle,
      ReportTarget.profilePhoto => l.reportPhotoTitle,
      ReportTarget.managerRating => l.reportCommentTitle,
      ReportTarget.taskComment => l.reportCommentTitle,
    };
    final reasons = [l.reportReasonAbuse, l.reportReasonThreat, l.reportReasonSpam, l.reportReasonOther];
    // Urdu (a worker) in the Nastaliq face; English in the app's Lexend.
    TextStyle body(double size, {Color color = MColors.ink, FontWeight weight = FontWeight.w500}) => ur
        ? AppText.urdu(size: size + 1, color: color, height: 1.8)
        : MText.body(color: color, weight: weight).copyWith(fontSize: size);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        padding: EdgeInsets.fromLTRB(
            MShape.gutter, 12, MShape.gutter, math.max(20, MediaQuery.of(context).padding.bottom + 12)),
        decoration: const BoxDecoration(
          color: MColors.page,
          borderRadius: BorderRadius.vertical(top: Radius.circular(MShape.card)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: MColors.line, borderRadius: MShape.r(2)),
              ),
            ),
            const SizedBox(height: 14),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const MIconBadge(Icons.flag_outlined, size: 40, tone: MTone.clay),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: ur ? AppText.urdu(size: 20, height: 1.9) : MText.pageTitle()),
                  Text(l.reportHint, style: body(13, color: MColors.muted, weight: FontWeight.w400)),
                ]),
              ),
            ]),
            const SizedBox(height: 12),
            MCard(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Column(children: [
                for (var i = 0; i < reasons.length; i++)
                  InkWell(
                    borderRadius: MShape.r(MShape.field),
                    onTap: () => setState(() => _reason = i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                      child: Row(children: [
                        Icon(_reason == i ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                            size: 22, color: _reason == i ? MColors.forest : MColors.line),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(reasons[i],
                              style: body(14.5, color: _reason == i ? MColors.forest : MColors.ink)),
                        ),
                      ]),
                    ),
                  ),
              ]),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _details,
              maxLength: 400,
              minLines: 1,
              maxLines: 3,
              style: body(14, weight: FontWeight.w400),
              cursorColor: MColors.forest,
              decoration: InputDecoration(
                hintText: l.reportDetailsHint,
                hintStyle: body(14, color: MColors.muted, weight: FontWeight.w400),
                counterText: '',
                filled: true,
                fillColor: MColors.card,
                border: OutlineInputBorder(
                    borderRadius: MShape.r(MShape.field), borderSide: const BorderSide(color: MColors.cardBorder)),
                enabledBorder: OutlineInputBorder(
                    borderRadius: MShape.r(MShape.field), borderSide: const BorderSide(color: MColors.cardBorder)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: MShape.r(MShape.field), borderSide: const BorderSide(color: MColors.forest, width: 1.6)),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _sending ? null : () => _send(reasons),
              style: FilledButton.styleFrom(
                backgroundColor: MColors.clay,
                minimumSize: const Size(double.infinity, 52),
                shape: RoundedRectangleBorder(borderRadius: MShape.r(MShape.button)),
              ),
              child: _sending
                  ? const SizedBox(
                      width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
                  : Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.flag_rounded, size: 18, color: Colors.white),
                      const SizedBox(width: 8),
                      Text(l.reportSend, style: body(15, color: Colors.white, weight: FontWeight.w600)),
                    ]),
            ),
          ],
        ),
      ),
    );
  }
}
