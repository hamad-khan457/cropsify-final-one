import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../manager_theme.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../widgets/manager_ui.dart';
import '../new_task_screen.dart';
import '../task_report_screen.dart';
import '../task_review_screen.dart';

class TasksTab extends StatefulWidget {
  const TasksTab({super.key});
  @override
  State<TasksTab> createState() => _TasksTabState();
}

class _TasksTabState extends State<TasksTab> {
  /// Opens on everything, so a task just created is always in sight.
  String filter = 'all';

  @override
  void initState() {
    super.initState();
    // After the first frame: loadTasks calls notifyListeners, and doing that
    // during build would rebuild the tree mid-build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AppState>().loadTasks();
    });
  }

  Future<void> _refresh() => context.read<AppState>().loadTasks();

  void _open(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  void _newTask() => _open(const NewTaskScreen());

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final all = app.tasks;
    final tasks = all.where((t) => _group(app, t) == filter || filter == 'all').toList();
    final assigned = all.where((t) => _withManager(app, t)).length;
    final waiting = all.where((t) => t.status == TaskStatus.pendingReview).toList();
    final closed = all.length - assigned - waiting.length;
    final filters = [
      ('all', 'All', all.length),
      ('assigned', 'With manager', assigned),
      ('review', 'To review', app.reviewCount),
      ('done', 'Closed', closed),
    ];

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
                kicker: waiting.isEmpty
                    ? '$assigned with your manager'
                    : '$assigned with your manager · ${waiting.length} to review',
                title: 'Tasks',
                trailing: MSecondaryButton(
                  label: 'Report',
                  icon: Icons.insights_rounded,
                  color: MColors.forest,
                  compact: true,
                  onTap: () => _open(const TaskReportScreen()),
                ),
              ),
              if (waiting.isNotEmpty) ...[
                mGap,
                _ReviewBanner(tasks: waiting),
              ],
              mGap,
              // Filter chips scroll sideways.
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                child: Row(
                  children: [
                    for (final f in filters) ...[
                      MChoiceChip(
                        label: '${f.$2} · ${f.$3}',
                        selected: filter == f.$1,
                        onTap: () => setState(() => filter = f.$1),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
              mGap,
              if (all.isEmpty)
                MEmptyState(
                  icon: Icons.check_circle_outline,
                  message: 'No tasks yet. Give your manager their first task.',
                  actions: [MPrimaryButton(label: 'New task', icon: Icons.add, compact: true, onTap: _newTask)],
                )
              else if (tasks.isEmpty)
                const MEmptyState(
                  icon: Icons.filter_list,
                  tone: MTone.neutral,
                  compact: true,
                  message: 'Tasks at this stage will appear here.',
                )
              else
                for (final t in tasks) ...[
                  _TaskCard(task: t, closed: _group(app, t) == 'done'),
                  const SizedBox(height: 12),
                ],
            ],
          ),
        ),
        if (all.isNotEmpty)
          Positioned(right: 20, bottom: 16, child: MFab(label: 'New task', onTap: _newTask)),
      ],
    );
  }

  /// Which filter a task falls under.
  static String _group(AppState app, TaskItem t) => t.status == TaskStatus.pendingReview
      ? 'review'
      : _withManager(app, t)
          ? 'assigned'
          : 'done';

  /// Work still in the manager's hands: new (`pending` reads as assigned), started,
  /// marked done but not yet submitted, or sent back for redo. A sent-back task
  /// and a cancelled one share [TaskStatus.rejected], so the server's own status
  /// tells them apart; only approved and cancelled work is closed.
  static bool _withManager(AppState app, TaskItem t) => switch (t.status) {
        TaskStatus.assigned || TaskStatus.inProgress || TaskStatus.submitted || TaskStatus.done => true,
        TaskStatus.rejected => app.taskModelFor(t)?.status == 'needs_redo',
        TaskStatus.pendingReview || TaskStatus.approved => false,
      };
}

/// The tasks waiting on the landowner, at the top of the list.
class _ReviewBanner extends StatelessWidget {
  final List<TaskItem> tasks;
  const _ReviewBanner({required this.tasks});

  @override
  Widget build(BuildContext context) {
    final first = tasks.first;
    final n = tasks.length;
    return MCard(
      color: MColors.hero,
      padding: const EdgeInsets.all(16),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskReviewScreen(task: first))),
      child: Row(children: [
        Container(
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: const Color(0x24FFFFFF), borderRadius: MShape.r(MShape.field)),
          child: const Icon(Icons.image_search_rounded, color: Colors.white, size: 24),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(n == 1 ? '1 task to review' : '$n tasks to review',
                style: MText.cardTitle(color: Colors.white)),
            const SizedBox(height: 2),
            Text('${first.title} · ${first.proof} photo${first.proof == 1 ? '' : 's'}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.secondary(color: MColors.heroText)),
          ]),
        ),
        const SizedBox(width: 8),
        Container(
          width: 36,
          height: 36,
          decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
          child: const Icon(Icons.arrow_forward_rounded, size: 20, color: MColors.hero),
        ),
      ]),
    );
  }
}

/// One task: status and priority, title, where and who, and what can be done
/// with it now.
class _TaskCard extends StatelessWidget {
  final TaskItem task;

  /// Approved or cancelled: nothing left to do.
  final bool closed;
  const _TaskCard({required this.task, required this.closed});

  @override
  Widget build(BuildContext context) {
    void open() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskReviewScreen(task: task)));
    final review = task.status == TaskStatus.pendingReview;
    final approved = closed && task.status == TaskStatus.approved;
    final done = task.subtasks.where((s) => s.done).length;
    final total = task.subtasks.length;

    return MCard(
      onTap: open,
      // Finished work steps back; work waiting on the landowner steps forward.
      color: closed ? MColors.quiet : MColors.card,
      outlined: closed,
      highlight: review ? MColors.brass.withOpacity(.55) : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              MPill(task.status.label, tone: task.status.tone, icon: approved ? Icons.check : null),
              MPill(task.priority.label, tone: task.priority.tone),
            ]),
          ),
          if (closed) const Icon(Icons.lock_outline, size: 16, color: MColors.muted, semanticLabel: 'Locked'),
        ]),
        const SizedBox(height: 12),
        Text(task.title, style: MText.cardTitle(color: closed ? MColors.body : MColors.ink)),
        const SizedBox(height: 10),
        Wrap(spacing: 14, runSpacing: 4, children: [
          MMeta(Icons.place_outlined, task.parcel),
          MMeta(Icons.person_outline, task.mgr),
          if (task.due.isNotEmpty) MMeta(Icons.event_outlined, closed ? task.due : 'Due ${task.due}'),
        ]),
        if (total > 0 && !closed) ...[
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: Text('Jobs', style: MText.secondary())),
            Text('$done of $total', style: MText.secondary(color: MColors.ink, weight: FontWeight.w600)),
          ]),
          const SizedBox(height: 6),
          MProgressBar(done / total),
        ],
        const SizedBox(height: 14),
        if (review)
          Row(children: [
            Expanded(
              flex: 3,
              child: MPrimaryButton(
                  label: 'Review · ${task.proof} photo${task.proof == 1 ? '' : 's'}',
                  icon: Icons.image_search_rounded,
                  compact: true,
                  onTap: open),
            ),
            const SizedBox(width: 8),
            Expanded(flex: 2, child: MSecondaryButton(label: 'Details', compact: true, onTap: open)),
          ])
        else
          Container(
            padding: const EdgeInsets.only(top: 10),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: MColors.skeleton))),
            child: Row(children: [
              Expanded(
                child: Text(approved ? 'Approved — locked' : closed ? 'Closed' : 'View details',
                    style: MText.secondary(
                        color: closed ? MColors.muted : MColors.forest, weight: FontWeight.w600)),
              ),
              Icon(closed ? Icons.lock_outline : Icons.chevron_right_rounded,
                  size: closed ? 16 : 22, color: closed ? MColors.muted : MColors.forest),
            ]),
          ),
      ]),
    );
  }
}
