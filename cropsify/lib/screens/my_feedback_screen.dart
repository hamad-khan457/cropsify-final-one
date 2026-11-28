import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/manager_pay_model.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../theme.dart';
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
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        backgroundColor: AppColors.paper,
        elevation: 0,
        foregroundColor: AppColors.ink,
        title: Text(l.feedbackAboutMeTitle, style: AppText.serif(size: 20)),
      ),
      body: reviews == null
          ? Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!))
          : reviews.isEmpty
              ? Center(child: Text(l.feedbackEmpty, style: AppText.sans(size: 13, color: AppColors.muted)))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 30),
                  itemCount: reviews.length,
                  separatorBuilder: (_, __) => const Divider(color: AppColors.line),
                  itemBuilder: (context, i) {
                    final r = reviews[i];
                    final month = r.month == null ? '' : '${r.month!.year}-${r.month!.month.toString().padLeft(2, '0')}';
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${'★' * r.stars}${'☆' * (5 - r.stars)}  $month',
                                  style: AppText.sans(size: 12, color: AppColors.brass, weight: FontWeight.w600)),
                              const SizedBox(height: 4),
                              Text(r.noteHidden ? l.moderationHiddenMessage : r.note!,
                                  style: AppText.sans(
                                      size: 13,
                                      color: r.noteHidden ? AppColors.muted : AppColors.ink,
                                      weight: FontWeight.w400)),
                            ],
                          ),
                        ),
                        if (!r.noteHidden && r.id != null)
                          IconButton(
                            tooltip: l.reportAction,
                            icon: const Icon(Icons.flag_outlined, size: 18, color: AppColors.muted),
                            onPressed: () => showReportSheet(context, target: ReportTarget.managerRating, entityId: r.id!),
                          ),
                      ],
                    );
                  },
                ),
    );
  }
}
