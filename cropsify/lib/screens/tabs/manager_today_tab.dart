import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/sample_data.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../add_expense_screen.dart';
import '../crop_scan_screen.dart';
import '../irrigation_screen.dart';
import '../manager_task_detail_screen.dart';

class ManagerTodayTab extends StatelessWidget {
  const ManagerTodayTab({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    const parcels = SampleData.managerParcels;
    // The auto-agent task the briefing card points at.
    final autoTask = app.mgrTasks.where((t) => t.from == 'Auto agent').firstOrNull;

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        const Kicker('Field operations', track: .24),
        const SizedBox(height: 9),
        Text('Two parcels under your watch today.', style: AppText.serif(size: 31, height: 1.16)),
        const SizedBox(height: 16),
        Row(
          children: parcels
              .map((p) => Expanded(
                    child: Container(
                      margin: EdgeInsets.only(right: p == parcels.last ? 0 : 16),
                      padding: const EdgeInsets.only(top: 12),
                      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p.name, style: AppText.serif(size: 18, height: 1.1)),
                          const SizedBox(height: 5),
                          Kicker('${p.crop} — ${p.acres} ac', size: 9, track: .14),
                        ],
                      ),
                    ),
                  ))
              .toList(),
        ),
        const SizedBox(height: 24),
        _KpiGrid(app: app),
        const SizedBox(height: 24),
        Container(
          padding: const EdgeInsets.all(22),
          decoration: const BoxDecoration(color: AppColors.forest),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('AUTO-ASSIGNED · HIGH',
                  style: AppText.kicker(color: AppColors.brass, size: 8.5, letterSpacing: .24)),
              const SizedBox(height: 12),
              Text(
                'An investigation task was created for the Green Acres SE zone — likely water stress. Reach the GPS pin and file photo proof today.',
                style: AppText.serif(size: 19, height: 1.44, color: AppColors.cream, style: FontStyle.italic),
              ),
              if (autoTask != null) ...[
                const SizedBox(height: 18),
                InkWell(
                  onTap: () => Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => ManagerTaskDetailScreen(task: autoTask))),
                  child: Container(
                    padding: const EdgeInsets.only(bottom: 5),
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: AppColors.brass.withOpacity(.5))),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Open task',
                            style: AppText.kicker(color: AppColors.brass, size: 9.5, letterSpacing: .2)),
                        const SizedBox(width: 9),
                        const Icon(Icons.arrow_forward, size: 14, color: AppColors.brass),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 28),
        const Kicker('Field tools', track: .24),
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(color: AppColors.line, border: Border.all(color: AppColors.line)),
          child: Row(
            children: [
              _tool(context, 'Scan crop', Icons.center_focus_weak,
                  () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CropScanScreen()))),
              _tool(context, 'Log expense', Icons.receipt_long_outlined,
                  () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AddExpenseScreen())),
                  last: false),
              _tool(context, 'Irrigation', Icons.water_drop_outlined,
                  () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const IrrigationScreen())),
                  last: true),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tool(BuildContext context, String label, IconData icon, VoidCallback onTap, {bool last = false}) {
    return Expanded(
      child: Container(
        color: AppColors.card,
        margin: EdgeInsets.only(right: last ? 0 : 1),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 8),
            child: Column(
              children: [
                Icon(icon, size: 20, color: AppColors.forest),
                const SizedBox(height: 11),
                Text(label.toUpperCase(),
                    textAlign: TextAlign.center,
                    style: AppText.kicker(color: AppColors.moss, size: 8.5, letterSpacing: .14)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _KpiGrid extends StatelessWidget {
  final AppState app;
  const _KpiGrid({required this.app});

  @override
  Widget build(BuildContext context) {
    final kpis = [
      ('Tasks today', '${app.mgrTasks.length}', '2 overdue', Icons.fact_check_outlined),
      ('Workers present', '${app.mgrActiveWorkers}', 'of ${app.workers.length} rostered', Icons.groups_outlined),
      ('Field alerts', '2', '1 investigation', Icons.warning_amber_outlined),
      ('Budget left', '38%', 'of PKR 1.26M', Icons.payments_outlined),
    ];
    return Container(
      decoration: BoxDecoration(color: AppColors.line, border: Border.all(color: AppColors.line)),
      child: GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisSpacing: 1,
        mainAxisSpacing: 1,
        childAspectRatio: 1.15,
        children: kpis.map((k) {
          return Container(
            color: AppColors.card,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    SizedBox(
                      width: 76,
                      child: Text(k.$1.toUpperCase(),
                          style: AppText.sans(
                              size: 8.5,
                              color: AppColors.faint,
                              weight: FontWeight.w600,
                              height: 1.6,
                              letterSpacing: 8.5 * .16)),
                    ),
                    Icon(k.$4, size: 16, color: AppColors.brass),
                  ],
                ),
                const Spacer(),
                Text(k.$2, style: AppText.serif(size: 34, height: 1)),
                const SizedBox(height: 5),
                Text(k.$3, style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }
}
