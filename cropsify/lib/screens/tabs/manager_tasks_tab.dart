import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../manager_theme.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../widgets/common.dart' show showToast;
import '../../widgets/manager_ui.dart';
import '../manager_task_detail_screen.dart';
import '../new_task_screen.dart';

/// The list filters along the top of the tab.
enum _Filter { all, needsMe, review, done }

extension on _Filter {
  String get label => switch (this) {
        _Filter.all => 'All',
        _Filter.needsMe => 'Needs me',
        _Filter.review => 'Waiting for review',
        _Filter.done => 'Done',
      };

  bool matches(TaskItem t) => switch (this) {
        _Filter.all => true,
        _Filter.needsMe => const [TaskStatus.assigned, TaskStatus.inProgress, TaskStatus.rejected]
            .contains(t.status),
        _Filter.review => const [TaskStatus.submitted, TaskStatus.pendingReview].contains(t.status),
        _Filter.done => const [TaskStatus.done, TaskStatus.approved].contains(t.status),
      };
}

class ManagerTasksTab extends StatefulWidget {
  const ManagerTasksTab({super.key});
  @override
  State<ManagerTasksTab> createState() => _ManagerTasksTabState();
}

class _ManagerTasksTabState extends State<ManagerTasksTab> {
  _Filter _filter = _Filter.all;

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

  void _newTask() =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewTaskScreen()));

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final tasks = app.mgrTasks;
    final open = tasks.where((t) => t.status != TaskStatus.done).length;
    // Overdue comes from the server's task records; the sample set has none.
    final overdueIds = app.myTasks?.where((t) => t.isOverdue).map((t) => t.id).toSet() ?? const <String>{};
    final shown = tasks.where(_filter.matches).toList();

    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _refresh,
          color: MColors.forest,
          child: ListView(
            // Room under the last card for the floating "New task" button.
            padding: mTabPadding(context).copyWith(bottom: 96),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              MScreenHeading(
                kicker: overdueIds.isEmpty ? '$open open' : '$open open · ${overdueIds.length} overdue',
                title: 'Tasks',
              ),
              mGap,
              // Filter chips scroll sideways and run to the screen edges.
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                child: Row(
                  children: [
                    for (final f in _Filter.values) ...[
                      MChoiceChip(
                        label: '${f.label} · ${tasks.where(f.matches).length}',
                        selected: _filter == f,
                        onTap: () => setState(() => _filter = f),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
              mGap,
              if (tasks.isEmpty)
                MEmptyState(
                  icon: Icons.check_circle_outline,
                  message: 'No tasks yet.',
                  actions: [MPrimaryButton(label: 'New task', icon: Icons.add, compact: true, onTap: _newTask)],
                )
              else if (shown.isEmpty)
                MEmptyState(
                  icon: Icons.filter_list,
                  tone: MTone.neutral,
                  message: 'Nothing under "${_filter.label}" right now.',
                )
              else
                for (final t in shown) ...[
                  _TaskCard(task: t, overdue: overdueIds.contains(t.id)),
                  const SizedBox(height: 12),
                ],
              // Pull-to-refresh hint, as on the design's empty state.
              if (tasks.isEmpty) ...[
                const SizedBox(height: 8),
                Center(child: Text('Pull down to refresh.', style: MText.pill(color: MColors.muted))),
              ],
            ],
          ),
        ),
        if (tasks.isNotEmpty)
          Positioned(
            right: 20,
            bottom: 16,
            child: MFab(label: 'New task', onTap: _newTask),
          ),
      ],
    );
  }
}

class _TaskCard extends StatelessWidget {
  final TaskItem task;
  final bool overdue;
  const _TaskCard({required this.task, required this.overdue});

  @override
  Widget build(BuildContext context) {
    final locked = task.status == TaskStatus.done || task.status == TaskStatus.approved;
    final done = task.subtasks.where((s) => s.done).length;
    final total = task.subtasks.length;
    final app = context.read<AppState>();

    void openDetail() => Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => ManagerTaskDetailScreen(task: task)));

    return MCard(
      onTap: openDetail,
      // Finished work steps back; overdue work steps forward.
      color: locked ? MColors.quiet : MColors.card,
      outlined: locked,
      highlight: overdue && !locked ? const Color(0xFFE9B9AD) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    MPill(task.status.label,
                        tone: task.status.tone, icon: locked ? Icons.check : null),
                    MPill(task.priority.label, tone: task.priority.tone),
                  ],
                ),
              ),
              if (overdue && !locked)
                const MPill('Overdue', tone: MTone.overdue, icon: Icons.schedule)
              else if (locked)
                const Icon(Icons.lock_outline, size: 16, color: MColors.muted, semanticLabel: 'Locked'),
            ],
          ),
          const SizedBox(height: 12),
          Text(task.title, style: MText.cardTitle(color: locked ? MColors.body : MColors.ink)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              MMeta(Icons.place_outlined, task.parcel),
              MMeta(Icons.person_outline, task.worker.isEmpty ? 'Unassigned' : task.worker),
              if (task.due.isNotEmpty)
                overdue && !locked
                    ? MMeta(Icons.event_outlined, 'Was due ${task.due}',
                        color: MColors.clay, weight: FontWeight.w500)
                    : MMeta(Icons.event_outlined, locked ? task.due : 'Due ${task.due}'),
            ],
          ),
          if (total > 0 && !locked) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(child: Text('Steps', style: MText.secondary())),
                Text('$done of $total', style: MText.secondary(color: MColors.ink, weight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: 6),
            MProgressBar(done / total),
          ],
          // A real task is evidence and the server has no delete for it;
          // removing it here would only hide it on this phone.
          if (!locked && !app.isLiveTask(task)) ...[
            const SizedBox(height: 4),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                onPressed: () {
                  app.deleteMgrTask(task);
                  showToast(context, 'Task removed');
                },
                style: TextButton.styleFrom(foregroundColor: MColors.clay),
                icon: const Icon(Icons.delete_outline, size: 18),
                label: Text('Remove', style: MText.secondary(color: MColors.clay, weight: FontWeight.w600)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
