import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../crop_scan_screen.dart';
import '../irrigation_screen.dart';
import '../manager_task_detail_screen.dart';

class ManagerTodayTab extends StatelessWidget {
  const ManagerTodayTab({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final today = app.mgrTasks.where((t) => t.status != TaskStatus.done).take(3).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        const Kicker('Field operations'),
        const SizedBox(height: 9),
        Text('Good to see you, Bilal.', style: AppText.serif(size: 31, height: 1.16)),
        const SizedBox(height: 20),
        Container(
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line))),
          child: Row(
            children: [
              _stat('${app.mgrActiveWorkers}', 'Workers on-site'),
              _stat('${app.mgrSubmittedCount}', 'Awaiting review'),
              _stat('${app.mgrTasks.length}', 'Open tasks'),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
          decoration: BoxDecoration(color: AppColors.forest, borderRadius: BorderRadius.circular(2)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                const Icon(Icons.auto_awesome, size: 14, color: AppColors.brass),
                const SizedBox(width: 9),
                Text('Priority today', style: AppText.kicker(color: AppColors.brass, size: 8.5)),
              ]),
              const SizedBox(height: 15),
              Text(
                'Nitrogen application on Chak 12 North is complete and submitted — approve it, then send Rashid to the tube-well repair.',
                style: AppText.serif(size: 19, height: 1.44, color: AppColors.cream, style: FontStyle.italic),
              ),
            ],
          ),
        ),
        const SizedBox(height: 30),
        const SectionHeaderRow(title: 'Tools'),
        const SizedBox(height: 14),
        Container(
          color: AppColors.line,
          child: Row(
            children: [
              _tool(context, 'Crop scan', Icons.center_focus_weak, () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CropScanScreen()))),
              _tool(context, 'Irrigation', Icons.water_drop_outlined, () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const IrrigationScreen()))),
            ],
          ),
        ),
        const SizedBox(height: 30),
        const SectionHeaderRow(title: 'Today\'s tasks'),
        ...today.map((t) => InkWell(
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ManagerTaskDetailScreen(task: t))),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 2),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t.status.label.toUpperCase(), style: AppText.kicker(color: t.status.color, size: 8.5)),
                    const SizedBox(height: 7),
                    Text(t.title, style: AppText.serif(size: 20, height: 1.24)),
                    const SizedBox(height: 5),
                    Text('${t.parcel.toUpperCase()} — ${t.worker.toUpperCase()}', style: AppText.kicker(size: 10, letterSpacing: .6)),
                  ],
                ),
              ),
            )),
      ],
    );
  }

  Widget _stat(String value, String label) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        alignment: Alignment.centerLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value, style: AppText.serif(size: 26, color: AppColors.forest, height: 1)),
            const SizedBox(height: 6),
            Kicker(label, size: 8),
          ],
        ),
      ),
    );
  }

  Widget _tool(BuildContext context, String label, IconData icon, VoidCallback onTap) {
    return Expanded(
      child: Container(
        color: AppColors.card,
        margin: const EdgeInsets.only(right: 1),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 8),
            child: Column(
              children: [
                Icon(icon, size: 20, color: AppColors.forest),
                const SizedBox(height: 11),
                Text(label.toUpperCase(), textAlign: TextAlign.center, style: AppText.kicker(color: AppColors.moss, size: 8.5, letterSpacing: .8)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
