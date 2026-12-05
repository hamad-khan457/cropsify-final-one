import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/models/worker_model.dart';
import '../../l10n/l10n.dart';
import '../../manager_theme.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../widgets/manager_ui.dart';
import '../../widgets/worker_ui.dart';

/// Attendance is read-only for the worker: the recorded days, with a note
/// explaining that GPS check-in writes them automatically.
class WorkerAttendanceTab extends StatelessWidget {
  const WorkerAttendanceTab({super.key});

  /// What the listen button reads on this tab.
  static String spokenSummary(AppLocalizations l, AppState app) => l.sentences([
        l.attendanceMarkedAutomaticallyGpsCheck,
        l.speakDaysPresent(app.attendance.where((a) => a.present).length),
      ]);

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final l = AppLocalizations.of(context);
    final present = app.attendance.where((a) => a.present).length;
    // The server's records carry the date and whether the worker was late;
    // the sample rows (before sign-in) carry neither, so only counts show.
    final records = app.myAttendance;
    final late = records?.where((r) => r.status == 'late').length ?? 0;
    final onTime = records == null ? present : records.where((r) => r.status == 'present').length;
    final leave = records == null
        ? app.attendance.length - present
        : records.where((r) => r.status != 'present' && r.status != 'late').length;

    return ListView(
      padding: mTabPadding(context),
      children: [
        WPageTitle(title: l.attendanceAttendance, spoken: () => spokenSummary(l, app)),
        mGap,
        MCard(
          color: MColors.leafWash,
          child: Row(
            children: [
              const MIconBadge(Icons.my_location_rounded, tone: MTone(MColors.card, MColors.forest)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(l.attendanceMarkedAutomaticallyGpsCheck,
                    style: wStyle(l.attendanceMarkedAutomaticallyGpsCheck,
                        MText.body(color: MColors.forest, weight: FontWeight.w500).copyWith(fontSize: 14))),
              ),
              const SizedBox(width: 8),
              Text('$present', style: MText.figure(size: 26, color: MColors.forest)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _count(Icons.check_circle_rounded, MTone.leaf, l.attendanceDayPresent, onTime),
          const SizedBox(width: 8),
          _count(Icons.schedule_rounded, MTone.amber, l.attendanceDayLate, late),
          const SizedBox(width: 8),
          _count(Icons.event_busy_rounded, MTone.clay, l.attendanceDayLeave, leave),
        ]),
        if (records != null && records.isNotEmpty) ...[
          mGap,
          _MonthGrid(records: records),
        ],
        mGap,
        if (app.attendance.isEmpty && app.workLoading)
          ...wSkeletons(3)
        else if (app.attendance.isEmpty)
          MEmptyState(icon: Icons.event_busy_rounded, compact: true, message: l.attendanceNoAttendanceRecordedMonth)
        else
          MCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Column(
              children: [
                for (var i = 0; i < app.attendance.length; i++) _row(context, l, app.attendance[i], i == app.attendance.length - 1),
              ],
            ),
          ),
      ],
    );
  }

  /// One count: an icon, the number and what it counts.
  Widget _count(IconData icon, MTone tone, String label, int n) => Expanded(
        child: MCard(
          radius: MShape.tile,
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            MIconBadge(icon, size: 32, tone: tone),
            const SizedBox(height: 8),
            Text('$n', style: MText.figure(size: 22)),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: wStyle(label, MText.secondary())),
          ]),
        ),
      );

  Widget _row(BuildContext context, AppLocalizations l, AttendanceDay a, bool last) {
    final status = a.present ? l.attendanceDayPresent : l.attendanceDayLeave;
    final time = a.inSince != null
        ? l.attendanceInSince(a.inSince!)
        : a.workedHours != null
            ? l.attendanceHours(a.workedHours!.toStringAsFixed(1))
            : a.hrs;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: last ? null : const Border(bottom: BorderSide(color: MColors.skeleton)),
      ),
      child: Row(
        children: [
          MIconBadge(a.present ? Icons.check_circle_rounded : Icons.event_busy_rounded,
              size: 38, tone: a.present ? MTone.leaf : MTone.amber),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(a.day, style: wStyle(a.day, MText.body(weight: FontWeight.w600))),
              Text(status,
                  style: wStyle(status, MText.secondary(color: a.present ? MColors.forest : MColors.amber, weight: FontWeight.w600))),
            ]),
          ),
          const SizedBox(width: 8),
          Text(time, textAlign: TextAlign.end, style: wStyle(time, MText.body(color: MColors.forest, weight: FontWeight.w600).copyWith(fontSize: 14))),
        ],
      ),
    );
  }
}

/// The month as a calendar: each recorded day coloured by what happened —
/// green present, amber late, red leave or absent — and today ringed.
class _MonthGrid extends StatelessWidget {
  final List<AttendanceModel> records;
  const _MonthGrid({required this.records});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final ml = MaterialLocalizations.of(context);
    final byDay = <int, String>{};
    DateTime? month;
    for (final r in records) {
      final d = DateTime.tryParse(r.workDate);
      if (d == null) continue;
      month ??= DateTime(d.year, d.month);
      if (d.year == month.year && d.month == month.month) byDay[d.day] = r.status;
    }
    final m = month ?? DateTime(DateTime.now().year, DateTime.now().month);
    final days = DateTime(m.year, m.month + 1, 0).day;
    // Blank cells before the 1st, so it falls under its weekday.
    final first = DateTime(m.year, m.month).weekday % 7; // Sunday = 0
    final lead = (first - ml.firstDayOfWeekIndex) % 7;
    // Urdu day names written out (Flutter's short letters are Latin even in
    // Urdu); English uses the one-letter names.
    const urduDays = ['اتوار', 'پیر', 'منگل', 'بدھ', 'جمعرات', 'جمعہ', 'ہفتہ']; // Sunday first
    final names = [
      for (var i = 0; i < 7; i++)
        l.isUrdu ? urduDays[(ml.firstDayOfWeekIndex + i) % 7] : ml.narrowWeekdays[(ml.firstDayOfWeekIndex + i) % 7]
    ];
    final today = DateTime.now();

    Color? fill(String? status) => switch (status) {
          'present' => MColors.barGood,
          'late' => MColors.barWarn,
          null => null,
          _ => MColors.clay,
        };

    return MCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const MIconBadge(Icons.calendar_month_rounded, size: 34),
          const SizedBox(width: 10),
          Expanded(
            child: Text('${l.attendanceThisMonth} · ${ml.formatMonthYear(m)}',
                style: wStyle(l.attendanceThisMonth, MText.body(weight: FontWeight.w600))),
          ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          for (final n in names)
            Expanded(
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(n, style: wStyle(n, MText.pill(color: MColors.muted)).copyWith(height: 1.4)),
                ),
              ),
            ),
        ]),
        const SizedBox(height: 6),
        GridView.count(
          crossAxisCount: 7,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
          children: [
            for (var i = 0; i < lead; i++) const SizedBox.shrink(),
            for (var d = 1; d <= days; d++)
              Builder(builder: (context) {
                final c = fill(byDay[d]);
                final isToday = today.year == m.year && today.month == m.month && today.day == d;
                return Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c ?? MColors.field,
                    borderRadius: MShape.r(10),
                    border: isToday ? Border.all(color: MColors.forest, width: 2) : null,
                  ),
                  child: Text('$d',
                      style: MText.pill(color: c == null ? MColors.muted : Colors.white, weight: FontWeight.w600)),
                );
              }),
          ],
        ),
      ]),
    );
  }
}
