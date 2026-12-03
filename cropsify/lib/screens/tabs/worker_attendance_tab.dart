import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../l10n/l10n.dart';
import '../../state/app_state.dart';
import '../../theme.dart';

/// Attendance is read-only for the worker: the mock lists the recorded days
/// with a note explaining that GPS check-in writes them automatically.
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
    final rtl = app.lang == 'ur';

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        Text(l.attendanceAttendance,
            style: rtl ? AppText.urdu(size: 30, height: 2.1) : AppText.serif(size: 30, height: 1.2)),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration:
              BoxDecoration(color: const Color(0xFFEFEADF), borderRadius: context.corners.br),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Icon(Icons.location_on_outlined, size: 18, color: AppColors.brassDeep),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  l.attendanceMarkedAutomaticallyGpsCheck,
                  style: rtl
                      ? AppText.urdu(size: 11.5, color: AppColors.muted, height: 2.1)
                      : AppText.sans(
                          size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.2),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        if (app.attendance.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Text(
              l.attendanceNoAttendanceRecordedMonth,
              style: rtl
                  ? AppText.urdu(size: 12, color: AppColors.muted, height: 2)
                  : AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400),
            ),
          ),
        ...app.attendance.map((a) => Container(
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
              child: Row(
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle, color: a.present ? AppColors.moss : AppColors.amber),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(a.day,
                        style: rtl ? AppText.urdu(size: 18, height: 2) : AppText.serif(size: 18)),
                  ),
                  const SizedBox(width: 14),
                  Text(
                    a.present ? l.attendancePresent : l.attendanceLeave,
                    style: rtl
                        ? AppText.urdu(size: 9, color: AppColors.faint, height: 1.4)
                        : AppText.kicker(size: 9, letterSpacing: .14),
                  ),
                  const SizedBox(width: 14),
                  SizedBox(
                    width: 96,
                    child: Text(
                        a.inSince != null
                            ? l.attendanceInSince(a.inSince!)
                            : a.workedHours != null
                                ? l.attendanceHours(a.workedHours!.toStringAsFixed(1))
                                : a.hrs,
                        textAlign: TextAlign.end,
                        style: AppText.serif(size: 15, color: AppColors.moss)),
                  ),
                ],
              ),
            )),
      ],
    );
  }
}
