import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/farm_models.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// The dated season plan for a parcel (FR2.12, FR5.5, FR8.5).
///
/// This used to render `SampleData.cropSchedules[crop]`, falling back to the
/// sugarcane schedule for any crop not in that map — so a wheat parcel was shown
/// a sugarcane calendar, with dates, and a "Confirm & save" button that saved
/// nothing.
///
/// It now reads `GET /plans/calendar?parcelId=`, which is generated per parcel
/// when a crop recommendation is accepted. Three things only the real data can
/// show, and all three matter more than the timeline itself:
///
/// * **Moved dates.** `original_date` never changes, so when the weather job
///   reschedules an activity the screen can say what moved and why. A calendar
///   that silently rewrites itself is worse than no calendar.
/// * **What is already done**, rather than a fixed list of future stages.
/// * **A task**, from any pending activity. That is the whole point of a plan in
///   a system for absent landowners, and it was unreachable from here.
class SeasonalCalendarScreen extends StatefulWidget {
  final String crop;
  final Parcel? parcel;
  const SeasonalCalendarScreen({super.key, this.crop = '', this.parcel});

  @override
  State<SeasonalCalendarScreen> createState() => _SeasonalCalendarScreenState();
}

class _SeasonalCalendarScreenState extends State<SeasonalCalendarScreen> {
  List<PlanActivity>? activities;
  String? _error;
  String? _busyActivityId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    if (!app.isAuthenticated) {
      setState(() => activities = const []);
      return;
    }
    setState(() => _error = null);
    try {
      final list = await app.calendarFor(parcelId: widget.parcel?.id);
      if (mounted) setState(() => activities = list);
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _createTask(PlanActivity a) async {
    setState(() { _busyActivityId = a.id; _error = null; });
    try {
      await context.read<AppState>().createTaskFromActivity(a.id);
      if (!mounted) return;
      showToast(context, 'Task created for ${a.title}');
      await _load();
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busyActivityId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.parcel;
    final list = activities;
    final crop = widget.crop.isEmpty
        ? (list?.firstOrNull?.cropName ?? 'Season')
        : widget.crop;

    final done = list?.where((a) => a.status == 'done').length ?? 0;
    final moved = list?.where((a) => a.scheduledDate != a.originalDate).length ?? 0;

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(
              title: '$crop calendar',
              subtitle: p == null ? null : '${p.name} · ${p.acres} ac',
            ),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.brass,
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  children: [
                    Container(
                      decoration: const BoxDecoration(
                        border: Border(
                            top: BorderSide(color: AppColors.ink),
                            bottom: BorderSide(color: AppColors.line)),
                      ),
                      child: Row(
                        children: [
                          _stat('Activities',
                              list == null ? '—' : '$done of ${list.length} done',
                              AppColors.ink),
                          // Surfaced, not hidden: a plan that moved under the
                          // owner's feet is the thing they most need told.
                          _stat('Rescheduled', list == null ? '—' : '$moved',
                              moved > 0 ? AppColors.amber : AppColors.moss, left: true),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    const Kicker('Full schedule', size: 9, track: .2),
                    const SizedBox(height: 14),

                    if (_error != null)
                      _note('Could not load the calendar. $_error', AppColors.amber)
                    else if (list == null)
                      _note('Loading the season plan…', AppColors.faint)
                    else if (list.isEmpty)
                      _note(
                          'No seasonal plan for this parcel yet. A plan is generated '
                          'when you accept a crop recommendation — until then there '
                          'is nothing dated to show.',
                          AppColors.muted)
                    else
                      ...list.asMap().entries.map((e) => _row(e.value, e.key == list.length - 1)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(PlanActivity a, bool last) {
    final movedFrom = a.scheduledDate != a.originalDate ? a.originalDate : null;
    final isDone = a.status == 'done';
    final hasTask = a.status == 'task_created' || a.taskId != null;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The rail sits under the dot centre; a completed stage is filled in
          // moss, the last one in clay.
          SizedBox(
            width: 9,
            child: Column(
              children: [
                Container(
                  width: 9,
                  height: 9,
                  margin: const EdgeInsets.only(top: 3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isDone
                        ? AppColors.moss
                        : last
                            ? AppColors.clay
                            : AppColors.brass,
                    border: Border.all(color: AppColors.paper, width: 2),
                  ),
                ),
                Expanded(
                  child: Container(
                    width: 1,
                    margin: EdgeInsets.only(bottom: last ? 6 : 0),
                    color: AppColors.line2,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Kicker(
                    [
                      a.scheduledDate,
                      if (a.stage != null && a.stage!.isNotEmpty) a.stage!,
                    ].join(' · '),
                    size: 8.5,
                    track: .14,
                    color: isDone ? AppColors.moss : AppColors.brass,
                  ),
                  const SizedBox(height: 3),
                  Text(a.title, style: AppText.serif(size: 19, height: 1.2)),
                  if (a.details != null && a.details!.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(a.details!,
                        style: AppText.sans(
                            size: 12,
                            color: AppColors.muted,
                            weight: FontWeight.w400,
                            height: 1.5)),
                  ],

                  // FR8.5: the move is the news, not the new date.
                  if (movedFrom != null) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: AppColors.amberWash,
                        border: Border.all(color: AppColors.amber.withOpacity(.3)),
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: Text(
                        'Moved from $movedFrom'
                        '${a.rescheduleReason == null ? '' : ' — ${a.rescheduleReason}'}',
                        style: AppText.sans(
                            size: 11.5,
                            color: AppColors.amber,
                            weight: FontWeight.w500,
                            height: 1.45),
                      ),
                    ),
                  ],

                  const SizedBox(height: 8),
                  if (isDone)
                    Text('DONE',
                        style: AppText.kicker(color: AppColors.moss, size: 8.5, letterSpacing: .16))
                  else if (hasTask)
                    Text('TASK CREATED',
                        style: AppText.kicker(color: AppColors.slate, size: 8.5, letterSpacing: .16))
                  else
                    SizedBox(
                      height: 38,
                      child: OutlineActionButton(
                        label: _busyActivityId == a.id ? 'Creating…' : 'Create task',
                        height: 38,
                        fontSize: 9,
                        color: AppColors.forest,
                        borderColor: AppColors.line2,
                        onTap: _busyActivityId == null ? () => _createTask(a) : null,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _note(String text, Color color) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 30),
        child: Text(text,
            style: AppText.sans(
                size: 12.5, color: color, weight: FontWeight.w400, height: 1.6)),
      );

  Widget _stat(String label, String value, Color color, {bool left = false}) {
    return Expanded(
      child: Container(
        padding: EdgeInsets.fromLTRB(left ? 14 : 0, 16, 0, 16),
        decoration: left
            ? const BoxDecoration(border: Border(left: BorderSide(color: AppColors.line)))
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Kicker(label, size: 8, track: .14),
            const SizedBox(height: 4),
            Text(value, style: AppText.serif(size: 20, color: color, height: 1.2)),
          ],
        ),
      ),
    );
  }
}
