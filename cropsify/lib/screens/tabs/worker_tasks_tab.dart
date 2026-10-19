import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../worker_task_detail_screen.dart';

/// The worker's full task list. The mock shows every assignment in one
/// uninterrupted run — no kicker above the title and no status filters.
class WorkerTasksTab extends StatelessWidget {
  const WorkerTasksTab({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final rtl = app.lang == 'ur';

    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
        children: [
          Text(rtl ? 'میرے کام' : 'My Tasks',
              style: rtl ? AppText.urdu(size: 30, height: 2.1) : AppText.serif(size: 30, height: 1.2)),
          const SizedBox(height: 16),
          if (app.workerTasks.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 22),
              child: Text(
                rtl
                    ? 'ابھی کوئی کام نہیں دیا گیا۔ مینیجر کام دے گا تو یہاں نظر آئے گا۔'
                    : 'No jobs given to you yet. When your manager assigns one, it appears here.',
                style: rtl
                    ? AppText.urdu(size: 12, color: AppColors.muted, height: 2)
                    : AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400),
              ),
            ),
          ...app.workerTasks.map((t) => InkWell(
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => WorkerTaskDetailScreen(task: t))),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 2),
                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(shape: BoxShape.circle, color: t.priority.color),
                          ),
                          const SizedBox(width: 10),
                          Text(t.status.label.toUpperCase(),
                              style: AppText.kicker(color: t.status.color, size: 8.5, letterSpacing: .16)),
                        ],
                      ),
                      const SizedBox(height: 9),
                      Text(rtl ? t.titleUr : t.titleEn,
                          style: rtl
                              ? AppText.urdu(size: 21, height: 2.1)
                              : AppText.serif(size: 21, height: 1.2)),
                      const SizedBox(height: 6),
                      Text(rtl ? t.parcelUr : t.parcelEn,
                          style: rtl
                              ? AppText.urdu(size: 10.5, color: AppColors.faint, height: 2)
                              : AppText.sans(
                                  size: 10.5, color: AppColors.faint, weight: FontWeight.w400)),
                    ],
                  ),
                ),
              )),
        ],
      ),
    );
  }
}
