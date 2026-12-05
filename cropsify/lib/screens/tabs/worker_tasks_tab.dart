import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../l10n/l10n.dart';
import '../../manager_theme.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../widgets/common.dart' show taskTypeIcon;
import '../../widgets/manager_ui.dart';
import '../../widgets/worker_ui.dart';
import '../worker_task_detail_screen.dart';

/// The worker's full task list: every job in one run, each a card showing
/// what kind of work it is, where, its status and its priority.
class WorkerTasksTab extends StatelessWidget {
  const WorkerTasksTab({super.key});

  /// What the listen button reads on this tab: how many jobs, then each one.
  static String spokenSummary(AppLocalizations l, AppState app) => l.sentences([
        l.speakTasks(app.workerTasks.length),
        ...app.workerTasks.map((t) => '${l.pick(en: t.titleEn, ur: t.titleUr)}، ${taskStatusLabel(l, t.status)}'),
      ]);

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final l = AppLocalizations.of(context);
    final rtl = app.lang == 'ur';

    return ListView(
      padding: mTabPadding(context),
      children: [
        WPageTitle(title: l.tasksMyTasks, spoken: () => spokenSummary(l, app)),
        mGap,
        if (app.workerTasks.isEmpty && app.workLoading)
          ...wSkeletons(3)
        else if (app.workerTasks.isEmpty)
          MEmptyState(icon: Icons.task_alt_rounded, compact: true, message: l.tasksNoJobsGivenYet),
        for (final t in app.workerTasks) ...[
          MCard(
            radius: MShape.tile,
            padding: const EdgeInsets.all(14),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => WorkerTaskDetailScreen(task: t))),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MIconBadge(taskTypeIcon('${t.titleEn} ${t.titleUr}')),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(rtl ? t.titleUr : t.titleEn,
                          style: wStyle(rtl ? t.titleUr : t.titleEn,
                              MText.body(weight: FontWeight.w600).copyWith(fontSize: 16))),
                      if ((rtl ? t.parcelUr : t.parcelEn).isNotEmpty)
                        Row(children: [
                          const Icon(Icons.place_outlined, size: 15, color: MColors.muted),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(rtl ? t.parcelUr : t.parcelEn,
                                style: wStyle(rtl ? t.parcelUr : t.parcelEn, MText.secondary())),
                          ),
                        ]),
                      const SizedBox(height: 8),
                      Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                        WStatusPill(t.status),
                        WPriority(t.priority),
                      ]),
                      // How far a real, open job has got.
                      if (t.live && t.steps.isNotEmpty && t.status == TaskStatus.assigned) ...[
                        const SizedBox(height: 10),
                        WStepsBar(done: t.stepsDone, total: t.steps.length),
                      ],
                    ],
                  ),
                ),
                Icon(rtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, color: MColors.forest),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}
