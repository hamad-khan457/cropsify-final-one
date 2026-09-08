import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../add_worker_screen.dart';
import '../worker_detail_screen.dart';

class ManagerWorkersTab extends StatelessWidget {
  const ManagerWorkersTab({super.key});
  @override
  Widget build(BuildContext context) {
    final workers = context.watch<AppState>().workers;
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Kicker('Roster'),
                const SizedBox(height: 9),
                Text('Workers', style: AppText.serif(size: 31, height: 1.16)),
              ],
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AddWorkerScreen())),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFFCFC7B6)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              ),
              child: Text('Add', style: AppText.kicker(color: AppColors.forest, size: 9)),
            ),
          ],
        ),
        const SizedBox(height: 22),
        ...workers.map((w) => InkWell(
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => WorkerDetailScreen(worker: w))),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 18),
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
                child: Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: w.present ? AppColors.moss : AppColors.line2)),
                      child: Center(child: Text(w.initials, style: AppText.serif(size: 15))),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(w.name, style: AppText.serif(size: 19, height: 1.1)),
                          const SizedBox(height: 4),
                          Kicker('${w.role} — ${w.present ? w.gps : 'Not checked in'}', size: 10),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(w.rating > 0 ? w.rating.toStringAsFixed(1) : '—', style: AppText.serif(size: 17, color: AppColors.brass)),
                        const SizedBox(height: 3),
                        Text(w.present ? 'ON-SITE' : 'OFF', style: AppText.kicker(color: w.present ? AppColors.moss : AppColors.faint, size: 7.5)),
                      ],
                    ),
                  ],
                ),
              ),
            )),
      ],
    );
  }
}
