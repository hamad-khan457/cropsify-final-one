import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../l10n/l10n.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../worker_task_detail_screen.dart';

/// The worker's full task list. The mock shows every assignment in one
/// uninterrupted run — no kicker above the title and no status filters.
class WorkerTasksTab extends StatelessWidget {
  const WorkerTasksTab({super.key});

  /// What the listen button reads on this tab: how many jobs, then each one.
  static String spokenSummary(AppLocalizations l, AppState app) => l.sentences([
        l.speakTasks(app.workerTasks.length),
        ...app.workerTasks.map((t) =>
            '${l.pick(en: t.titleEn, ur: t.titleUr)}، ${taskStatusLabel(l, t.status)}'),
      ]);

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final l = AppLocalizations.of(context);
    final rtl = app.lang == 'ur';

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        Text(l.tasksMyTasks,
            style: rtl ? AppText.urdu(size: 30, height: 2.1) : AppText.serif(size: 30, height: 1.2)),
        const SizedBox(height: 16),
        if (app.workerTasks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Text(
              l.tasksNoJobsGivenYet,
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
                        Icon(taskStatusIcon(t.status), size: 13, color: t.status.color),
                        const SizedBox(width: 6),
                        Text(
                            rtl ? taskStatusLabel(l, t.status) : taskStatusLabel(l, t.status).toUpperCase(),
                            style: rtl
                                ? AppText.urdu(size: 10, color: t.status.color, height: 1.4)
                                : AppText.kicker(color: t.status.color, size: 8.5, letterSpacing: .16)),
                      ],
                    ),
                    const SizedBox(height: 9),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: EdgeInsets.only(top: rtl ? 12 : 4),
                          child: Icon(taskTypeIcon('${t.titleEn} ${t.titleUr}'),
                              size: 20, color: AppColors.brassDeep),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(rtl ? t.titleUr : t.titleEn,
                              style: rtl
                                  ? AppText.urdu(size: 21, height: 2.1)
                                  : AppText.serif(size: 21, height: 1.2)),
                        ),
                      ],
                    ),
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
    );
  }
}
