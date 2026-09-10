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
  final details = TextEditingController();
  String parcel = SampleData.parcels.first.name;
  String manager = SampleData.managers.firstWhere((m) => m.assigned).name;
  Priority priority = Priority.medium;

  @override
  void dispose() {
    title.dispose();
    details.dispose();
    super.dispose();
  }

  void _create() {
    if (title.text.trim().isEmpty) {
      showToast(context, 'Enter a task title');
      return;
    }
    context.read<AppState>().addTask(TaskItem(
          id: 't${DateTime.now().millisecondsSinceEpoch}',
          title: title.text.trim(),
          parcel: parcel,
          mgr: manager,
          status: TaskStatus.assigned,
          proof: 0,
          priority: priority,
          due: 'This week',
          from: 'You',
          details: details.text.trim(),
        ));
    showToast(context, 'Task created & assigned to $manager');
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Create task'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
                children: [
                  UnderlineField(label: 'Task title', hint: 'e.g. Apply potassium spray', controller: title),
                  const SizedBox(height: 22),
                  const FieldLabel('Details'),
                  const SizedBox(height: 8),
                  TextField(
                    controller: details,
                    maxLines: 4,
                    style: AppText.sans(size: 14, color: AppColors.ink, weight: FontWeight.w400, height: 1.5),
                    cursorColor: AppColors.brass,
                    decoration: InputDecoration(
                      hintText: 'Instructions, quantities, success criteria…',
                      hintStyle: AppText.sans(size: 14, color: AppColors.faint, weight: FontWeight.w400),
                      filled: true,
                      fillColor: AppColors.card,
                      contentPadding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                      border: const OutlineInputBorder(borderSide: BorderSide(color: AppColors.hair)),
                      enabledBorder: const OutlineInputBorder(borderSide: BorderSide(color: AppColors.hair)),
                      focusedBorder: const OutlineInputBorder(borderSide: BorderSide(color: AppColors.brass)),
                    ),
                  ),
                  const SizedBox(height: 22),
                  const FieldLabel('Parcel'),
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
                  const FieldLabel('Assign to manager'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: SampleData.managers.where((m) => m.assigned).map((m) {
                      final on = manager == m.name;
                      return _chip(m.name, on, () => setState(() => manager = m.name));
                    }).toList(),
                  ),
                  const SizedBox(height: 22),
                  const FieldLabel('Priority'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: Priority.values.map((p) {
                      final on = priority == p;
                      return _chip(p.label, on, () => setState(() => priority = p), wide: true);
                    }).toList(),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
              decoration: const BoxDecoration(
                color: AppColors.paper,
                border: Border(top: BorderSide(color: AppColors.line)),
              ),
              child: PrimaryButton(label: 'Create & assign task', height: 56, onTap: _create),
            ),
          ],
        ),
      ),
    );
  }

  /// Option chip: brass-wash fill when picked, matching the mock's selected state.
  Widget _chip(String label, bool on, VoidCallback onTap, {bool wide = false}) {
    return InkWell(
      onTap: onTap,
      child: Container(
        // Priority chips are padded 16px either side; the rest 14px.
        padding: EdgeInsets.symmetric(horizontal: wide ? 16 : 14, vertical: 10),
        decoration: BoxDecoration(
          color: on ? AppColors.brassWash : Colors.transparent,
          border: Border.all(color: on ? AppColors.brass : AppColors.line),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(label,
            style: AppText.sans(size: 12, color: on ? AppColors.brassDeep : AppColors.muted, weight: FontWeight.w600)),
      ),
    );
  }
}
