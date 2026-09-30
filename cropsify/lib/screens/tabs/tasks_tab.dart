import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../new_task_screen.dart';
import '../task_review_screen.dart';

class TasksTab extends StatefulWidget {
  const TasksTab({super.key});
  @override
  State<TasksTab> createState() => _TasksTabState();
}

class _TasksTabState extends State<TasksTab> {
  String filter = 'review';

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
    final tasks = app.tasks.where((t) {
      if (filter == 'review') return t.status == TaskStatus.pendingReview;
      if (filter == 'active') return t.status == TaskStatus.inProgress;
      return t.status == TaskStatus.done || t.status == TaskStatus.approved || t.status == TaskStatus.rejected;
    }).toList();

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
                const Kicker('Operations', track: .24),
                const SizedBox(height: 9),
                Text('Tasks', style: AppText.serif(size: 31, height: 1.16)),
              ],
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewTaskScreen())),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFFCFC7B6)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              ),
              child: Text('NEW', style: AppText.kicker(color: AppColors.forest, size: 9, letterSpacing: .18)),
            ),
          ],
        ),
        const SizedBox(height: 24),
        // The active tab's 1.5px rule sits *over* the strip's hairline
        // (`margin-bottom:-1px` in the mock), so the hairline is painted behind.
        Stack(
          children: [
            const Positioned(bottom: 0, left: 0, right: 0, child: ThinDivider()),
            Row(
              children: [
                _tab('review', 'Review · ${app.reviewCount}'),
                const SizedBox(width: 26),
                _tab('active', 'Active'),
                const SizedBox(width: 26),
                _tab('done', 'Closed'),
              ],
            ),
          ],
        ),
        if (tasks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 64, horizontal: 20),
            child: Column(
              children: [
                const Icon(Icons.checklist_outlined, size: 30, color: Color(0xFFC3CBC4)),
                const SizedBox(height: 16),
                Text('Nothing awaiting you', style: AppText.serif(size: 21, color: AppColors.muted)),
                const SizedBox(height: 6),
                Text('Tasks at this stage will appear here.', style: AppText.sans(size: 12, color: const Color(0xFFA7ADA2), weight: FontWeight.w400)),
              ],
            ),
          ),
        ...tasks.map((t) => _TaskCard(task: t)),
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
        child: Text(label.toUpperCase(), style: AppText.kicker(color: on ? AppColors.ink : AppColors.faint, size: 9.5, letterSpacing: .16)),
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  final TaskItem task;
  const _TaskCard({required this.task});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskReviewScreen(task: task))),
      child: Container(
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 2),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(task.priority.label.toUpperCase(), style: AppText.kicker(color: task.priority.color, size: 8.5, letterSpacing: .18)),
              const SizedBox(width: 10),
              Container(width: 14, height: 1, color: AppColors.line2),
              const SizedBox(width: 10),
              Text(task.status.label.toUpperCase(), style: AppText.kicker(color: task.status.color, size: 8.5, letterSpacing: .18)),
            ],
          ),
          const SizedBox(height: 9),
          Text(task.title, style: AppText.serif(size: 22, height: 1.24)),
          const SizedBox(height: 7),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text('${task.parcel.toUpperCase()} — ${task.mgr.toUpperCase()}',
                    style: AppText.kicker(size: 10.5, letterSpacing: .13)),
              ),
              const SizedBox(width: 10),
              Text('DETAILS ›', style: AppText.kicker(color: AppColors.brass, size: 9, letterSpacing: .14)),
            ],
          ),
          if (task.status == TaskStatus.pendingReview) ...[
            const SizedBox(height: 15),
            InkWell(
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskReviewScreen(task: task))),
              child: Container(
                padding: const EdgeInsets.only(bottom: 5),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.brass))),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.image_search_outlined, size: 13, color: AppColors.brassDeep),
                    const SizedBox(width: 9),
                    Text('REVIEW PROOF · ${task.proof}', style: AppText.kicker(color: AppColors.brassDeep, size: 9.5, letterSpacing: .16)),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
      ),
    );
  }
}
