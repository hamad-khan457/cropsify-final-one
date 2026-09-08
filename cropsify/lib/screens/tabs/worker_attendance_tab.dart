import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

class WorkerAttendanceTab extends StatelessWidget {
  const WorkerAttendanceTab({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final rtl = app.lang == 'ur';
    final daysPresent = app.attendance.where((a) => a.present).length;

    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
        children: [
          Kicker(rtl ? 'حاضری' : 'This week'),
          const SizedBox(height: 9),
          Text(rtl ? 'حاضری' : 'Attendance', style: rtl ? AppText.urdu(size: 26) : AppText.serif(size: 31, height: 1.16)),
          const SizedBox(height: 22),
          Container(
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line))),
            child: Row(
              children: [
                _stat('$daysPresent/7', rtl ? 'دن حاضر' : 'Days present', right: true),
                _stat(app.workerCheckedIn ? (rtl ? 'حاضر' : 'On duty') : (rtl ? 'غیر حاضر' : 'Off'), rtl ? 'آج' : 'Today'),
              ],
            ),
          ),
          const SizedBox(height: 26),
          Row(
            children: app.attendance
                .map((a) => Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: Column(
                          children: [
                            Text(a.hrs, style: AppText.serif(size: 14, color: a.present ? AppColors.moss : AppColors.faint)),
                            const SizedBox(height: 8),
                            Container(
                              height: 70,
                              alignment: Alignment.bottomCenter,
                              child: FractionallySizedBox(
                                heightFactor: a.present ? (double.tryParse(a.hrs) ?? 0) / 9 : .04,
                                child: Container(color: a.present ? AppColors.moss : const Color(0xFFE7E1D3)),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(a.day.toUpperCase(), style: AppText.kicker(size: 7.5)),
                          ],
                        ),
                      ),
                    ))
                .toList(),
          ),
          const SizedBox(height: 30),
          SectionHeaderRow(title: rtl ? 'حاضری کا ریکارڈ' : 'Attendance log'),
          ...app.attendance.map((a) => Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                child: Row(
                  children: [
                    Icon(a.present ? Icons.check_circle_outline : Icons.remove_circle_outline, size: 16, color: a.present ? AppColors.moss : AppColors.faint),
                    const SizedBox(width: 12),
                    Expanded(child: Text(a.day, style: AppText.sans(size: 13.5, weight: FontWeight.w600))),
                    Text(a.present ? '${a.hrs} hrs' : (rtl ? 'غیر حاضر' : 'Absent'), style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400)),
                  ],
                ),
              )),
        ],
      ),
    );
  }

  Widget _stat(String value, String label, {bool right = false}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: right ? const BoxDecoration(border: Border(right: BorderSide(color: AppColors.line))) : null,
        alignment: Alignment.center,
        child: Column(
          children: [
            Text(value, style: AppText.serif(size: 22)),
            const SizedBox(height: 4),
            Kicker(label, size: 8),
          ],
        ),
      ),
    );
  }
}
