import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class ManagerTaskDetailScreen extends StatefulWidget {
  final TaskItem task;
  const ManagerTaskDetailScreen({super.key, required this.task});
  @override
  State<ManagerTaskDetailScreen> createState() => _ManagerTaskDetailScreenState();
}

class _ManagerTaskDetailScreenState extends State<ManagerTaskDetailScreen> {
  final newSubtask = TextEditingController();

  @override
  void dispose() {
    newSubtask.dispose();
    super.dispose();
  }

  void _assign() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.linen,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Assign worker', style: AppText.serif(size: 22)),
                const SizedBox(height: 16),
                ...SampleData.workers.map((w) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                        child: Center(child: Text(w.initials, style: AppText.serif(size: 12))),
                      ),
                      title: Text(w.name, style: AppText.sans(size: 13.5, weight: FontWeight.w600)),
                      subtitle: Text(w.role, style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                      onTap: () {
                        context.read<AppState>().assignWorker(widget.task, w.name);
                        Navigator.of(sheetContext).pop();
                      },
                    )),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AppState>();
    final t = widget.task;
    final doneCount = t.subtasks.where((s) => s.done).length;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: t.title, subtitle: '${t.parcel} — ${t.worker}'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line))),
                    child: Row(
                      children: [
                        Text(t.priority.label.toUpperCase(), style: AppText.kicker(color: t.priority.color, size: 8.5)),
                        const SizedBox(width: 10),
                        Container(width: 14, height: 1, color: AppColors.line2),
                        const SizedBox(width: 10),
                        Text(t.status.label.toUpperCase(), style: AppText.kicker(color: t.status.color, size: 8.5)),
                        const Spacer(),
                        Text('Due ${t.due}', style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Kicker('Subtasks — $doneCount/${t.subtasks.length}'),
                      InkWell(
                        onTap: _assign,
                        child: Text(t.worker.isEmpty || t.worker == 'Unassigned' ? 'Assign worker' : 'Reassign', style: AppText.kicker(color: AppColors.brass, size: 9.5)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ...t.subtasks.map((s) => Container(
                        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                        child: CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: AppColors.forest,
                          value: s.done,
                          onChanged: (_) => context.read<AppState>().toggleSubtask(t, s),
                          title: Text(
                            s.title,
                            style: AppText.sans(size: 13.5, weight: FontWeight.w500, color: s.done ? AppColors.faint : AppColors.ink)
                                .copyWith(decoration: s.done ? TextDecoration.lineThrough : null),
                          ),
                          secondary: IconButton(
                            padding: EdgeInsets.zero,
                            icon: const Icon(Icons.close, size: 16, color: AppColors.faint),
                            onPressed: () => context.read<AppState>().removeSubtask(t, s),
                          ),
                        ),
                      )),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: newSubtask,
                          style: AppText.sans(size: 13, weight: FontWeight.w400),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: 'Add a subtask…',
                            hintStyle: AppText.sans(size: 13, color: AppColors.faint, weight: FontWeight.w400),
                            border: const UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFCFC7B6))),
                            enabledBorder: const UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFCFC7B6))),
                            focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: AppColors.brass)),
                          ),
                          onSubmitted: (v) {
                            context.read<AppState>().addSubtask(t, v);
                            newSubtask.clear();
                          },
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.add, size: 20, color: AppColors.forest),
                        onPressed: () {
                          context.read<AppState>().addSubtask(t, newSubtask.text);
                          newSubtask.clear();
                        },
                      ),
                    ],
                  ),
                  if (t.status == TaskStatus.submitted) ...[
                    const SizedBox(height: 22),
                    Kicker('Photo proof · ${t.proof}'),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(child: _photo(const Color(0xFF3A4E3E))),
                        const SizedBox(width: 8),
                        Expanded(child: _photo(const Color(0xFF44583C))),
                      ],
                    ),
                    const SizedBox(height: 22),
                    PrimaryButton(label: 'Approve & close task', height: 56, onTap: () {
                      context.read<AppState>().markTaskDone(t);
                      showToast(context, 'Task marked done');
                      Navigator.of(context).maybePop();
                    }),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _photo(Color color) {
    return AspectRatio(
      aspectRatio: 1,
      child: Container(color: color),
    );
  }
}
