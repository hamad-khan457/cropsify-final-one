import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/ui_kit.dart';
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

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final all = app.tasks;
    final tasks = all.where((t) => _group(app, t) == filter || filter == 'all').toList();
    final assigned = all.where((t) => _withManager(app, t)).length;
    final waiting = all.where((t) => t.status == TaskStatus.pendingReview).toList();
    const filters = ['all', 'assigned', 'review', 'done'];

    return RefreshIndicator(
      onRefresh: _refresh,
      color: AppColors.forest,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          PageTitle(
            kicker: 'Operations',
            title: 'Tasks',
            actions: [
              AppButton.outline('Report',
                  onTap: () =>
                      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TaskReportScreen()))),
              AppButton.primary('New',
                  icon: Icons.add,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewTaskScreen()))),
            ],
          ),
          if (waiting.isNotEmpty) ...[
            const SizedBox(height: 18),
            _ReviewBanner(tasks: waiting),
          ],
          const SizedBox(height: 18),
          UnderlineTabs(
            labels: ['All · ${all.length}', 'Assigned · $assigned', 'Review · ${app.reviewCount}', 'Closed'],
            selected: filters.indexOf(filter),
            onChanged: (i) => setState(() => filter = filters[i]),
          ),
          const SizedBox(height: 14),
          if (tasks.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 56, horizontal: 20),
              child: Column(
                children: [
                  const Icon(Icons.checklist_outlined, size: 30, color: Color(0xFFC3CBC4)),
                  const SizedBox(height: 16),
                  Text(filter == 'all' ? 'No tasks yet' : 'Nothing here',
                      style: AppText.serif(size: 21, color: AppColors.muted)),
                  const SizedBox(height: 6),
                  Text(filter == 'all' ? 'Tap NEW to give your manager a task.' : 'Tasks at this stage will appear here.',
                      style: AppText.sans(size: 12, color: const Color(0xFFA7ADA2), weight: FontWeight.w400)),
                ],
              ),
            ),
          for (final t in tasks) _TaskCard(task: t, closed: _group(app, t) == 'done'),
        ],
      ),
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
    return Material(
      color: AppColors.brassWash,
      shape: RoundedRectangleBorder(
          borderRadius: context.corners.br, side: BorderSide(color: AppColors.brass.withOpacity(.35))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskReviewScreen(task: first))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
          child: Row(children: [
            const IconTile(Icons.image_search_outlined, background: AppColors.card),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(n == 1 ? '1 task is waiting for your review' : '$n tasks are waiting for your review',
                    style: AppText.sans(size: 13, weight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(height: 3),
                Text('${first.title} · ${first.proof} proof photo${first.proof == 1 ? '' : 's'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.sans(size: 11.5, color: AppColors.brassDeep, weight: FontWeight.w500)),
              ]),
            ),
            const Icon(Icons.chevron_right, color: AppColors.brassDeep),
          ]),
        ),
      ),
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

    return AppCard(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      onTap: open,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          StatusChip(label: task.status.label, color: task.status.color),
          const Spacer(),
          Text('${task.priority.label.toUpperCase()} PRIORITY',
              style: AppText.kicker(color: task.priority.color, size: 8.5, letterSpacing: .16)),
        ]),
        const SizedBox(height: 12),
        Text(task.title, style: AppText.serif(size: 21, height: 1.24)),
        const SizedBox(height: 10),
        MetaLine(Icons.place_outlined, task.parcel),
        const SizedBox(height: 6),
        MetaLine(Icons.person_outline, task.mgr),
        const SizedBox(height: 14),
        if (review)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(children: [
              Expanded(
                flex: 3,
                child: AppButton.primary('Review proof · ${task.proof}',
                    icon: Icons.image_search_outlined, expand: true, onTap: open),
              ),
              const SizedBox(width: 10),
              Expanded(flex: 2, child: AppButton.outline('Details', expand: true, onTap: open)),
            ]),
          )
        else if (closed && task.status == TaskStatus.approved)
          Container(
            constraints: const BoxConstraints(minHeight: 44),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
            child: Row(children: [
              const Icon(Icons.lock_outline, size: 13, color: AppColors.faint),
              const SizedBox(width: 8),
              Text('APPROVED — LOCKED', style: AppText.kicker(color: AppColors.faint, size: 9, letterSpacing: .16)),
            ]),
          )
        else
          InkWell(
            onTap: open,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
              child: Row(children: [
                Text('VIEW DETAILS ›', style: AppText.kicker(color: AppColors.brassDeep, size: 9, letterSpacing: .16)),
              ]),
            ),
          ),
      ]),
    );
  }
}
