import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../manager_task_detail_screen.dart';

class ManagerTasksTab extends StatefulWidget {
  const ManagerTasksTab({super.key});
  @override
  State<ManagerTasksTab> createState() => _ManagerTasksTabState();
}

class _ManagerTasksTabState extends State<ManagerTasksTab> {
  String filter = 'active';

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final tasks = app.mgrTasks.where((t) {
      if (filter == 'submitted') return t.status == TaskStatus.submitted;
      if (filter == 'active') return t.status == TaskStatus.assigned || t.status == TaskStatus.inProgress;
      return t.status == TaskStatus.done;
    }).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        const Kicker('Operations'),
        const SizedBox(height: 9),
        Text('Tasks', style: AppText.serif(size: 31, height: 1.16)),
        const SizedBox(height: 24),
        Container(
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
          child: Row(
            children: [
              _tab('active', 'Active'),
              const SizedBox(width: 26),
              _tab('submitted', 'Submitted · ${app.mgrSubmittedCount}'),
              const SizedBox(width: 26),
              _tab('done', 'Closed'),
            ],
          ),
        ),
        if (tasks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 64, horizontal: 20),
            child: Column(
              children: [
                const Icon(Icons.checklist_outlined, size: 30, color: Color(0xFFC3CBC4)),
                const SizedBox(height: 16),
                Text('Nothing here', style: AppText.serif(size: 21, color: AppColors.muted)),
              ],
            ),
          ),
        ...tasks.map((t) => InkWell(
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ManagerTaskDetailScreen(task: t))),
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
                        Container(width: 14, height: 1, color: AppColors.line2),
                        const SizedBox(width: 10),
                        Text(t.status.label.toUpperCase(), style: AppText.kicker(color: t.status.color, size: 8.5)),
                      ],
                    ),
                    const SizedBox(height: 9),
                    Text(t.title, style: AppText.serif(size: 22, height: 1.24)),
                    const SizedBox(height: 7),
                    Text('${t.parcel.toUpperCase()} — ${t.worker.toUpperCase()}', style: AppText.kicker(size: 10.5, letterSpacing: .7)),
                    const SizedBox(height: 8),
                    Text('${t.subtasks.where((s) => s.done).length}/${t.subtasks.length} subtasks complete',
                        style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                  ],
                ),
              ),
            )),
      ],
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
