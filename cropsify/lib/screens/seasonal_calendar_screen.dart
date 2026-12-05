import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/farm_models.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';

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
    final crop = widget.crop.isEmpty ? (list?.firstOrNull?.cropName ?? 'Season') : widget.crop;

    final done = list?.where((a) => a.status == 'done').length ?? 0;
    final moved = list?.where((a) => a.scheduledDate != a.originalDate).length ?? 0;

    return MPage(
      title: '$crop calendar',
      onRefresh: _load,
      children: [
        if (p != null)
          Row(children: [
            const Icon(Icons.place_outlined, size: 16, color: MColors.muted),
            const SizedBox(width: 6),
            Expanded(child: Text('${p.name} · ${p.acres} ac', style: MText.secondary())),
          ]),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: MStatTile(
              icon: Icons.task_alt_rounded,
              value: list == null ? '—' : '$done/${list.length}',
              label: 'Activities done',
            ),
          ),
          const SizedBox(width: 12),
          // Surfaced, not hidden: a plan that moved under the owner's feet is the
          // thing they most need told.
          Expanded(
            child: MStatTile(
              icon: Icons.event_repeat_rounded,
              tone: moved > 0 ? MTone.amber : MTone.leaf,
              value: list == null ? '—' : '$moved',
              label: 'Rescheduled',
            ),
          ),
        ]),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const MSectionLabel('Full schedule', strong: true),
          const SizedBox(height: 10),
          if (_error != null)
            MBanner('Could not load the calendar. $_error', kind: MBannerKind.error)
          else if (list == null)
            const MEmptyState(icon: Icons.hourglass_empty, compact: true, message: 'Loading the season plan…')
          else if (list.isEmpty)
            const MEmptyState(
              icon: Icons.calendar_month_outlined,
              compact: true,
              message: 'No seasonal plan for this parcel yet. A plan is generated when you accept a crop '
                  'recommendation — until then there is nothing dated to show.',
            )
          else
            MCard(
              padding: const EdgeInsets.fromLTRB(14, 16, 14, 4),
              child: Column(children: [
                for (final e in list.asMap().entries) _row(e.value, e.key == list.length - 1),
              ]),
            ),
        ]),
      ],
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
          // A timeline: a dot per activity on a thin rail; a finished one is a
          // green tick.
          SizedBox(
            width: 22,
            child: Column(
              children: [
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isDone ? MColors.forest : MColors.card,
                    border: Border.all(color: isDone ? MColors.forest : MColors.line, width: 2),
                  ),
                  child: isDone ? const Icon(Icons.check_rounded, size: 14, color: Colors.white) : null,
                ),
                if (!last) Expanded(child: Container(width: 2, color: MColors.track)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    MPill(a.scheduledDate, tone: isDone ? MTone.leaf : MTone.slate, icon: Icons.event_outlined),
                    if (a.stage != null && a.stage!.isNotEmpty) MPill(a.stage!, tone: MTone.neutral),
                  ]),
                  const SizedBox(height: 6),
                  Text(a.title, style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 16)),
                  if (a.details != null && a.details!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(a.details!, style: MText.secondary()),
                  ],

                  // FR8.5: the move is the news, not the new date.
                  if (movedFrom != null) ...[
                    const SizedBox(height: 8),
                    MBanner(
                      'Moved from $movedFrom${a.rescheduleReason == null ? '' : ' — ${a.rescheduleReason}'}',
                      kind: MBannerKind.warning,
                      icon: Icons.event_repeat_rounded,
                    ),
                  ],

                  const SizedBox(height: 8),
                  if (isDone)
                    const MPill('Done', tone: MTone.leaf, icon: Icons.check_rounded)
                  else if (hasTask)
                    const MPill('Task created', tone: MTone.slate, icon: Icons.assignment_turned_in_outlined)
                  else
                    MSecondaryButton(
                      label: _busyActivityId == a.id ? 'Creating…' : 'Create task',
                      icon: Icons.add_task_rounded,
                      color: MColors.forest,
                      compact: true,
                      onTap: _busyActivityId == null ? () => _createTask(a) : null,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
