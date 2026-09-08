import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class NewTaskScreen extends StatefulWidget {
  const NewTaskScreen({super.key});
  @override
  State<NewTaskScreen> createState() => _NewTaskScreenState();
}

class _NewTaskScreenState extends State<NewTaskScreen> {
  final title = TextEditingController();
  String? parcel;
  String? manager;
  Priority priority = Priority.medium;

  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  void _create() {
    if (title.text.trim().isEmpty || parcel == null || manager == null) {
      showToast(context, 'Fill in title, parcel and manager');
      return;
    }
    context.read<AppState>().addTask(TaskItem(
          id: 't${DateTime.now().millisecondsSinceEpoch}',
          title: title.text.trim(),
          parcel: parcel!,
          mgr: manager!,
          status: TaskStatus.assigned,
          proof: 0,
          priority: priority,
          due: 'This week',
          from: 'You',
        ));
    showToast(context, 'Task created and assigned');
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: 'New task'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  UnderlineField(label: 'Task title', hint: 'e.g. Apply nitrogen fertilizer', controller: title),
                  const SizedBox(height: 24),
                  FieldLabel('Parcel'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: SampleData.parcels.map((p) {
                      final on = parcel == p.name;
                      return _chip(p.name, on, () => setState(() => parcel = p.name));
                    }).toList(),
                  ),
                  const SizedBox(height: 22),
                  FieldLabel('Manager'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: SampleData.managers.map((m) {
                      final on = manager == m.name;
                      return _chip(m.name, on, () => setState(() => manager = m.name));
                    }).toList(),
                  ),
                  const SizedBox(height: 22),
                  FieldLabel('Priority'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: Priority.values.map((p) {
                      final on = priority == p;
                      return _chip(p.label, on, () => setState(() => priority = p), color: p.color);
                    }).toList(),
                  ),
                  const SizedBox(height: 30),
                  PrimaryButton(label: 'Create & assign task', height: 56, onTap: _create),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, bool on, VoidCallback onTap, {Color color = AppColors.forest}) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: on ? color : Colors.transparent,
          border: Border.all(color: on ? color : AppColors.line2),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(label, style: AppText.sans(size: 12, color: on ? AppColors.cream : AppColors.ink, weight: FontWeight.w600)),
      ),
    );
  }
}
