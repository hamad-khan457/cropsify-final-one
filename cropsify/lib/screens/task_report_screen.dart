import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/task_report_model.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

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
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Task report', subtitle: 'How the work is going'),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.brass,
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    if (parcels.length > 1) ...[
                      SizedBox(
                        height: 36,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            _chip('All parcels', null),
                            for (final p in parcels) _chip(p.name, p.id),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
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
                  child: CircularProgressIndicator(strokeWidth: 1.8, color: AppColors.brass)),
            ),
          ),
        if (_error != null) _notice(_error!),
        if (r != null && r.total == 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text('No tasks yet, so there is nothing to report.',
                style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400)),
          ),
        if (r != null && r.total > 0) ..._body(r),
      ];

  List<Widget> _body(TaskReport r) => [
        Row(
          children: [
            Expanded(child: _figure('Completed', r.completionRate == null ? '—' : '${r.completionRate}%',
                '${r.approved} of ${r.total} approved')),
            const SizedBox(width: 10),
            Expanded(child: _figure('Turnaround', _hours(r.avgHoursToApprove), 'created to approved')),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: _figure('Overdue', '${r.overdue}', 'past due, still open',
                ink: r.overdue > 0 ? AppColors.clay : AppColors.ink)),
            const SizedBox(width: 10),
            Expanded(child: _figure('Escalated', '${r.escalated}', 'sent to you after 24 h late',
                ink: r.escalated > 0 ? AppColors.amber : AppColors.ink)),
          ],
        ),
        const SizedBox(height: 26),
        const SectionHeaderRow(title: 'Who raised the work', titleSize: 20),
        const SizedBox(height: 10),
        for (final s in r.bySource) _sourceRow(s, r.total),
        const SizedBox(height: 26),
        const SectionHeaderRow(title: 'Often late', titleSize: 20),
        const SizedBox(height: 10),
        if (r.mostDelayed.isEmpty)
          Text('No recurring task keeps running late. A task appears here once the same one '
              'has been set at least twice.',
              style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.55)),
        for (final d in r.mostDelayed) _delayedRow(d),
      ];

  Widget _chip(String label, String? id) {
    final on = _parcelId == id;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: OutlinedButton(
        onPressed: () => _pick(id),
        style: OutlinedButton.styleFrom(
          backgroundColor: on ? AppColors.forest : null,
          side: BorderSide(color: on ? AppColors.forest : AppColors.line2),
          shape: context.corners.border,
          padding: const EdgeInsets.symmetric(horizontal: 13),
        ),
        child: Text(label, style: AppText.sans(size: 11, color: on ? AppColors.cream : AppColors.moss,
            weight: FontWeight.w500)),
      ),
    );
  }

  Widget _figure(String label, String value, String note, {Color ink = AppColors.ink}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.line),
        borderRadius: context.corners.br,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Kicker(label),
          const SizedBox(height: 8),
          Text(value, style: AppText.serif(size: 26, color: ink)),
          const SizedBox(height: 4),
          Text(note, style: AppText.sans(size: 10.5, color: AppColors.muted, weight: FontWeight.w400)),
        ],
      ),
    );
  }

  Widget _sourceRow(TaskSourceCount s, int total) {
    final share = total == 0 ? 0.0 : s.total / total;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(s.label, style: AppText.sans(size: 12.5, weight: FontWeight.w500)),
              Text('${s.total} · ${s.approved} approved',
                  style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: context.corners.brSmall,
            child: LinearProgressIndicator(
              value: share, minHeight: 5,
              backgroundColor: AppColors.line, color: AppColors.moss,
            ),
          ),
        ],
      ),
    );
  }

  Widget _delayedRow(DelayedTaskType d) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.line),
        borderRadius: context.corners.br,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(d.title.isEmpty ? '—' : d.title[0].toUpperCase() + d.title.substring(1),
                style: AppText.sans(size: 13, weight: FontWeight.w500)),
          ),
          Text('${d.escalated} of ${d.total} escalated · ${_hours(d.avgHours)}',
              style: AppText.sans(size: 10.5, color: AppColors.muted, weight: FontWeight.w400)),
        ],
      ),
    );
  }

  Widget _notice(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.clayWash,
          border: Border.all(color: AppColors.clay.withOpacity(.35)),
          borderRadius: context.corners.br,
        ),
        child: Text(text, style: AppText.sans(size: 12, color: AppColors.clay, weight: FontWeight.w500)),
      );
}
