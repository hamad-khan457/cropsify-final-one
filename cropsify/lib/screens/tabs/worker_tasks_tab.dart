import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../worker_task_detail_screen.dart';

class WorkerTasksTab extends StatefulWidget {
  const WorkerTasksTab({super.key});
  @override
  State<WorkerTasksTab> createState() => _WorkerTasksTabState();
}

class _WorkerTasksTabState extends State<WorkerTasksTab> {
  String filter = 'active';

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final rtl = app.lang == 'ur';
    final tasks = app.workerTasks.where((t) {
      if (filter == 'active') return t.status == TaskStatus.assigned || t.status == TaskStatus.inProgress;
      if (filter == 'submitted') return t.status == TaskStatus.submitted;
      return t.status == TaskStatus.approved || t.status == TaskStatus.rejected;
    }).toList();

    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
        children: [
          Kicker(rtl ? 'کام' : 'Assignments'),
          const SizedBox(height: 9),
          Text(rtl ? 'میرے کام' : 'My tasks', style: rtl ? AppText.urdu(size: 26) : AppText.serif(size: 31, height: 1.16)),
          const SizedBox(height: 24),
          Container(
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
            child: Row(
              children: [
                _tab('active', rtl ? 'جاری' : 'Active'),
                const SizedBox(width: 26),
                _tab('submitted', rtl ? 'جمع شدہ' : 'Submitted'),
                const SizedBox(width: 26),
                _tab('done', rtl ? 'مکمل' : 'Closed'),
              ],
            ),
          ),
          if (tasks.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 64),
              child: Center(child: Text(rtl ? 'کچھ نہیں' : 'Nothing here', style: rtl ? AppText.urdu(size: 18, color: AppColors.muted) : AppText.serif(size: 20, color: AppColors.muted))),
            ),
          ...tasks.map((t) => InkWell(
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => WorkerTaskDetailScreen(task: t))),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 2),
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
                      const SizedBox(height: 9),
                      Text(rtl ? t.titleUr : t.titleEn, style: rtl ? AppText.urdu(size: 19) : AppText.serif(size: 22, height: 1.24)),
                      const SizedBox(height: 6),
                      Text(rtl ? t.parcelUr : t.parcelEn, style: rtl ? AppText.urdu(size: 12, color: AppColors.muted) : AppText.kicker(size: 10.5)),
                    ],
                  ),
                ),
              )),
        ],
      ),
    );
  }

  Widget _tab(String id, String label) {
    final on = filter == id;
    return InkWell(
      onTap: () => setState(() => filter = id),
      child: Container(
        padding: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: on ? AppColors.ink : Colors.transparent, width: 1.5))),
        child: Text(label.toUpperCase(), style: AppText.kicker(color: on ? AppColors.ink : AppColors.faint, size: 9.5)),
      ),
    );
  }
}
