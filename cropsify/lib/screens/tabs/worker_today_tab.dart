import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../worker_task_detail_screen.dart';

class WorkerTodayTab extends StatelessWidget {
  const WorkerTodayTab({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final rtl = app.lang == 'ur';
    final active = app.workerTasks.where((t) => t.status == TaskStatus.assigned || t.status == TaskStatus.inProgress).toList();

    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
        children: [
          Kicker(rtl ? 'آج' : 'Today'),
          const SizedBox(height: 9),
          Text(rtl ? 'السلام علیکم، عمران' : 'Assalam-o-alaikum, Imran', style: rtl ? AppText.urdu(size: 26, height: 1.3) : AppText.serif(size: 31, height: 1.16)),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
            decoration: BoxDecoration(color: app.workerCheckedIn ? AppColors.forest : AppColors.card, border: Border.all(color: app.workerCheckedIn ? AppColors.forest : AppColors.line2)),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        (app.workerCheckedIn ? (rtl ? 'حاضر ہیں' : 'Checked in') : (rtl ? 'حاضر نہیں' : 'Not checked in')).toUpperCase(),
                        style: AppText.kicker(color: app.workerCheckedIn ? AppColors.brass : AppColors.muted, size: 8.5),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        app.workerCheckedIn ? app.workerSince : (rtl ? 'کام شروع کرنے کے لیے حاضری لگائیں' : 'Check in to start your day'),
                        style: rtl
                            ? AppText.urdu(size: 15, color: app.workerCheckedIn ? AppColors.cream : AppColors.ink)
                            : AppText.serif(size: 20, color: app.workerCheckedIn ? AppColors.cream : AppColors.ink),
                      ),
                    ],
                  ),
                ),
                OutlinedButton(
                  onPressed: () => context.read<AppState>().toggleCheckIn(),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: app.workerCheckedIn ? AppColors.brass : AppColors.forest),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  ),
                  child: Text(
                    (app.workerCheckedIn ? (rtl ? 'چیک آؤٹ' : 'Check out') : (rtl ? 'چیک ان' : 'Check in')).toUpperCase(),
                    style: AppText.kicker(color: app.workerCheckedIn ? AppColors.brass : AppColors.forest, size: 9),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Container(
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line))),
            child: Row(
              children: [
                _stat('${active.length}', rtl ? 'جاری کام' : 'Active tasks'),
                _stat(money(app.workerEarnedThisWeek), rtl ? 'اس ہفتے' : 'This week'),
              ],
            ),
          ),
          const SizedBox(height: 26),
          SectionHeaderRow(title: rtl ? 'آج کے کام' : 'Today\'s tasks'),
          ...active.map((t) => InkWell(
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => WorkerTaskDetailScreen(task: t))),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 2),
                  decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(t.priority.label.toUpperCase(), style: AppText.kicker(color: t.priority.color, size: 8.5)),
                          const SizedBox(width: 10),
                          Text(t.status.label.toUpperCase(), style: AppText.kicker(color: t.status.color, size: 8.5)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(rtl ? t.titleUr : t.titleEn, style: rtl ? AppText.urdu(size: 18) : AppText.serif(size: 21, height: 1.24)),
                      const SizedBox(height: 4),
                      Text(rtl ? t.parcelUr : t.parcelEn, style: rtl ? AppText.urdu(size: 12, color: AppColors.muted) : AppText.kicker(size: 10)),
                    ],
                  ),
                ),
              )),
        ],
      ),
    );
  }

  Widget _stat(String value, String label) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        alignment: Alignment.centerLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value, style: AppText.serif(size: 24, color: AppColors.forest, height: 1)),
            const SizedBox(height: 6),
            Kicker(label, size: 8),
          ],
        ),
      ),
    );
  }
}
