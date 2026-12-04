import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_pay_model.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/manager_ui.dart';
import '../widgets/report_sheet.dart';

/// A manager's monthly ratings with the landowners' written notes. The person a
/// comment is about is the one who can report it (FE-2), so this is where the
/// Report action on a rating lives.
class MyFeedbackScreen extends StatefulWidget {
  const MyFeedbackScreen({super.key});

  @override
  State<MyFeedbackScreen> createState() => _MyFeedbackScreenState();
}

class _MyFeedbackScreenState extends State<MyFeedbackScreen> {
  List<ManagerReview>? _reviews;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    final me = app.user?.id;
    if (me == null) return;
    try {
      final list = await app.managerReviews(me);
      if (mounted) setState(() => _reviews = list.where((r) => r.note != null || r.noteHidden).toList());
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final reviews = _reviews;
    return MPage(
      title: l.feedbackAboutMeTitle,
      onRefresh: _load,
      children: [
        if (reviews == null)
          _error == null
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(30),
                    child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
                  ),
                )
              : MBanner(_error!, kind: MBannerKind.error, actionLabel: l.settingsTryAgain, onAction: _load)
        else if (reviews.isEmpty)
          MEmptyState(icon: Icons.star_outline_rounded, tone: MTone.brass, message: l.feedbackEmpty)
        else
          for (final r in reviews)
            MCard(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const MIconBadge(Icons.star_rounded, tone: MTone.brass, size: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Text('${'★' * r.stars}${'☆' * (5 - r.stars)}',
                              style: MText.body(color: const Color(0xFFB8912F)).copyWith(fontSize: 14)),
                          const Spacer(),
                          if (r.month != null)
                            Text('${r.month!.year}-${r.month!.month.toString().padLeft(2, '0')}',
                                style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                        ]),
                        const SizedBox(height: 4),
                        Text(r.noteHidden ? l.moderationHiddenMessage : r.note!,
                            style: MText.body(color: r.noteHidden ? MColors.muted : MColors.ink).copyWith(fontSize: 14)),
                      ],
                    ),
                  ),
                  if (!r.noteHidden && r.id != null)
                    IconButton(
                      tooltip: l.reportAction,
                      icon: const Icon(Icons.flag_outlined, size: 20, color: MColors.forest),
                      onPressed: () => showReportSheet(context, target: ReportTarget.managerRating, entityId: r.id!),
                    ),
                ],
              ),
            ),
      ],
    );
  }
}
