import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../manager_task_detail_screen.dart';
import '../new_task_screen.dart';

class ManagerTasksTab extends StatefulWidget {
  const ManagerTasksTab({super.key});
  @override
  State<ManagerTasksTab> createState() => _ManagerTasksTabState();
}

class _ManagerTasksTabState extends State<ManagerTasksTab> {
  @override
  void initState() {
    super.initState();
    // Tasks the landowner created since sign-in are only on the server, so read
    // them on open. After the first frame: loadTasks calls notifyListeners.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AppState>().loadTasks();
    });
  }

  Future<void> _refresh() => context.read<AppState>().loadTasks();

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final tasks = app.mgrTasks;
    final open = tasks.where((t) => t.status != TaskStatus.done).length;

    return RefreshIndicator(
      onRefresh: _refresh,
      color: AppColors.forest,
      child: ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Kicker('$open open', track: .24),
                const SizedBox(height: 9),
                Text('Tasks', style: AppText.serif(size: 31, height: 1.16)),
              ],
            ),
            OutlinedButton(
              onPressed: () =>
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewTaskScreen())),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFFCFC7B6)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              ),
              child: Text('New',
                  style: AppText.kicker(color: AppColors.forest, size: 9, letterSpacing: .18)),
            ),
          ],
        ),
        const SizedBox(height: 14),
        ...tasks.map((t) => _TaskCard(task: t)),
      ],
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  final TaskItem task;
  const _TaskCard({required this.task});

  @override
  Widget build(BuildContext context) {
    final locked = task.status == TaskStatus.done || task.status == TaskStatus.approved;
    final done = task.subtasks.where((s) => s.done).length;

    void openDetail() => Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => ManagerTaskDetailScreen(task: task)));

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 2),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: openDetail,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(task.priority.label.toUpperCase(),
                        style: AppText.kicker(
                            color: task.priority.color, size: 8.5, letterSpacing: .18)),
                    const SizedBox(width: 10),
                    Container(width: 14, height: 1, color: AppColors.line2),
                    const SizedBox(width: 10),
                    Text(task.status.label.toUpperCase(),
                        style: AppText.kicker(
                            color: task.status.color, size: 8.5, letterSpacing: .18)),
                  ],
                ),
                const SizedBox(height: 8),
                Text(task.title, style: AppText.serif(size: 21, height: 1.22)),
                const SizedBox(height: 9),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text('${task.parcel.toUpperCase()} — ${task.worker.toUpperCase()}',
                          style: AppText.kicker(size: 10.5, letterSpacing: .12)),
                    ),
                    const SizedBox(width: 10),
                    Text('$done/${task.subtasks.length} subtasks',
                        style: AppText.sans(size: 10.5, color: AppColors.brass, weight: FontWeight.w400)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 13),
          if (locked)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline, size: 12, color: AppColors.faint),
                const SizedBox(width: 7),
                Text('Completed — locked',
                    style: AppText.kicker(color: AppColors.faint, size: 9, letterSpacing: .16)),
              ],
            )
          else
            Row(
              children: [
                _action(Icons.edit_outlined, 'Open', AppColors.brassDeep, openDetail),
                // A real task is evidence and the server has no delete for it;
                // removing it here would only hide it on this phone.
                if (!context.read<AppState>().isLiveTask(task)) ...[
                  const SizedBox(width: 20),
                  _action(Icons.delete_outline, 'Remove', AppColors.clay, () {
                    context.read<AppState>().deleteMgrTask(task);
                    showToast(context, 'Task removed');
                  }),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _action(IconData icon, String label, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 7),
          Text(label.toUpperCase(),
              style: AppText.kicker(color: color, size: 9, letterSpacing: .16)),
        ],
      ),
    );
  }
}
