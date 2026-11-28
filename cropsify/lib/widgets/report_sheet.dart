import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'common.dart';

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
    TextStyle body(double size) => ur
        ? AppText.urdu(size: size + 1, height: 1.8)
        : AppText.sans(size: size, weight: FontWeight.w500);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        padding: EdgeInsets.fromLTRB(26, 28, 26, math.max(30, MediaQuery.of(context).padding.bottom + 16)),
        decoration: const BoxDecoration(color: AppColors.linen),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: ur ? AppText.urdu(size: 22, height: 1.9) : AppText.serif(size: 24)),
            const SizedBox(height: 6),
            Text(l.reportHint, style: body(12).copyWith(color: AppColors.muted)),
            const SizedBox(height: 14),
            for (var i = 0; i < reasons.length; i++)
              InkWell(
                onTap: () => setState(() => _reason = i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(children: [
                    Icon(_reason == i ? Icons.radio_button_checked : Icons.radio_button_off,
                        size: 18, color: _reason == i ? AppColors.forest : AppColors.muted),
                    const SizedBox(width: 12),
                    Expanded(child: Text(reasons[i], style: body(13.5))),
                  ]),
                ),
              ),
            const SizedBox(height: 6),
            TextField(
              controller: _details,
              maxLength: 400,
              minLines: 1,
              maxLines: 3,
              style: body(13.5),
              decoration: InputDecoration(hintText: l.reportDetailsHint, counterText: ''),
            ),
            const SizedBox(height: 18),
            PrimaryButton(
              label: l.reportSend,
              loading: _sending,
              onTap: _sending ? null : () => _send(reasons),
            ),
          ],
        ),
      ),
    );
  }
}
