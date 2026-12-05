import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/task_report_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/manager_ui.dart';

/// Task performance report (M5 FE-9): completion rate, average turnaround,
/// overdue and escalated work, recurring tasks that keep running late, and who
/// raised the work - the landowner, the manager or one of the system's agents.
///
/// Every number is the server's (GET /tasks/reports); nothing is counted on the
/// phone, so the report agrees with the admin panel's insights.
class TaskReportScreen extends StatefulWidget {
  /// The parcel to open on; null for all parcels.
  final String? parcelId;

  /// Drawn inside another screen's list (the parcel's Manager tab): no page,
  /// header or parcel picker, just this parcel's report.
  final bool embedded;

  const TaskReportScreen({super.key, this.parcelId, this.embedded = false});

  @override
  State<TaskReportScreen> createState() => _TaskReportScreenState();
}

class _TaskReportScreenState extends State<TaskReportScreen> {
  late String? _parcelId = widget.parcelId;
  TaskReport? _report;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final r = await context.read<AppState>().taskReport(parcelId: _parcelId);
      if (mounted) setState(() => _report = r);
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _pick(String? parcelId) {
    if (parcelId == _parcelId) return;
    setState(() => _parcelId = parcelId);
    _load();
  }

  static String _hours(double? h) {
    if (h == null) return '—';
    if (h < 48) return '${h.toStringAsFixed(h < 10 ? 1 : 0)} h';
    return '${(h / 24).toStringAsFixed(1)} days';
  }

  @override
  Widget build(BuildContext context) {
    final parcels = context.watch<AppState>().parcelChoices;
    final r = _report;

    if (widget.embedded) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _content(r));
    }

    return Scaffold(
      backgroundColor: MColors.page,
      body: SafeArea(
        child: Column(
          children: [
            const MTopBar(title: 'Task report'),
            Expanded(
              child: RefreshIndicator(
                color: MColors.forest,
                onRefresh: _load,
                child: ListView(
                  padding: mTabPadding(context),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text('How the work on your land is going.', style: MText.secondary()),
                    ),
                    const SizedBox(height: 12),
                    if (parcels.length > 1) ...[
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        clipBehavior: Clip.none,
                        child: Row(
                          children: [
                            _chip('All parcels', null),
                            for (final p in parcels) _chip(p.name, p.id),
                          ],
                        ),
                      ),
                      mGap,
                    ],
                    ..._content(r),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Loading, error, empty or the figures: the part [TaskReportScreen.embedded] shows.
  List<Widget> _content(TaskReport? r) => [
        if (_loading && r == null)
          const Padding(
            padding: EdgeInsets.only(top: 40),
            child: Center(
              child: SizedBox(width: 26, height: 26,
                  child: CircularProgressIndicator(strokeWidth: 2.2, color: MColors.forest)),
            ),
          ),
        if (_error != null) MBanner(_error!, kind: MBannerKind.error),
        if (r != null && r.total == 0)
          const MEmptyState(
            icon: Icons.insights_rounded,
            compact: true,
            message: 'No tasks yet, so there is nothing to report.',
          ),
        if (r != null && r.total > 0) ..._body(r),
      ];

  List<Widget> _body(TaskReport r) => [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: MStatTile(
                icon: Icons.task_alt_rounded,
                value: r.completionRate == null ? '—' : '${r.completionRate}%',
                label: 'Completed',
                note: '${r.approved} of ${r.total} approved',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: MStatTile(
                icon: Icons.timer_outlined,
                tone: MTone.slate,
                value: _hours(r.avgHoursToApprove),
                label: 'Turnaround',
                note: 'created to approved',
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: MStatTile(
                icon: Icons.event_busy_rounded,
                tone: r.overdue > 0 ? MTone.clay : MTone.neutral,
                value: '${r.overdue}',
                label: 'Overdue',
                note: 'past due, still open',
                noteColor: r.overdue > 0 ? MColors.clay : null,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: MStatTile(
                icon: Icons.priority_high_rounded,
                tone: r.escalated > 0 ? MTone.amber : MTone.neutral,
                value: '${r.escalated}',
                label: 'Escalated',
                note: 'sent to you after 24 h late',
              ),
            ),
          ],
        ),
        mGap,
        const MSectionLabel('Who raised the work', strong: true),
        const SizedBox(height: 8),
        MCard(
          child: Column(
            children: [
              for (var i = 0; i < r.bySource.length; i++) ...[
                if (i > 0) const SizedBox(height: 14),
                _sourceRow(r.bySource[i], r.total),
              ],
            ],
          ),
        ),
        mGap,
        const MSectionLabel('Often late', strong: true),
        const SizedBox(height: 8),
        if (r.mostDelayed.isEmpty)
          const MEmptyState(
            icon: Icons.thumb_up_alt_outlined,
            compact: true,
            message: 'No recurring task keeps running late. A task shows here once the same one '
                'has been set at least twice.',
          ),
        for (final d in r.mostDelayed) ...[
          _delayedRow(d),
          const SizedBox(height: 10),
        ],
      ];

  Widget _chip(String label, String? id) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: MChoiceChip(label: label, selected: _parcelId == id, onTap: () => _pick(id)),
    );
  }

  static IconData _sourceIcon(String label) {
    final l = label.toLowerCase();
    if (l.contains('landowner') || l.contains('you')) return Icons.person_rounded;
    if (l.contains('manager')) return Icons.badge_rounded;
    return Icons.smart_toy_outlined;
  }

  Widget _sourceRow(TaskSourceCount s, int total) {
    final share = total == 0 ? 0.0 : s.total / total;
    return Row(
      children: [
        MIconBadge(_sourceIcon(s.label), size: 36),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(s.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 14)),
                  ),
                  Text('${s.total} · ${s.approved} approved', style: MText.pill(color: MColors.muted)),
                ],
              ),
              const SizedBox(height: 6),
              MProgressBar(share),
            ],
          ),
        ),
      ],
    );
  }

  Widget _delayedRow(DelayedTaskType d) {
    return MCard(
      radius: MShape.tile,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          const MIconBadge(Icons.schedule_rounded, tone: MTone.amber, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(d.title.isEmpty ? '—' : d.title[0].toUpperCase() + d.title.substring(1),
                    style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 14)),
                const SizedBox(height: 2),
                Text('${d.escalated} of ${d.total} escalated · avg ${_hours(d.avgHours)}',
                    style: MText.secondary()),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
