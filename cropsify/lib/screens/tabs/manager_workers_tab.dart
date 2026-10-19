import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../add_worker_screen.dart';
import '../hire_workers_screen.dart';
import '../worker_detail_screen.dart';

class ManagerWorkersTab extends StatelessWidget {
  const ManagerWorkersTab({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final workers = app.workers;
    final present = workers.where((w) => w.present).length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        Kicker('$present of ${workers.length} present', track: .24),
        const SizedBox(height: 9),
        Text('Worker roster', style: AppText.serif(size: 31, height: 1.16)),
        const SizedBox(height: 14),
        ...workers.map((w) => InkWell(
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => WorkerDetailScreen(worker: w))),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.brass),
                      ),
                      child: Center(child: Text(w.initials, style: AppText.serif(size: 13))),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(w.name, style: AppText.serif(size: 19, height: 1.1)),
                          const SizedBox(height: 4),
                          Kicker('${w.role} — ${w.gps}', size: 10, track: .1),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(w.present ? 'PRESENT' : 'ABSENT',
                            style: AppText.kicker(
                                color: w.present ? AppColors.moss : AppColors.faint,
                                size: 8.5,
                                letterSpacing: .14)),
                        const SizedBox(height: 3),
                        Text(w.checkIn,
                            style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                      ],
                    ),
                  ],
                ),
              ),
            )),
        const SizedBox(height: 22),
        OutlineActionButton(
          label: 'Hire workers in your region',
          height: 54,
          icon: Icons.person_search_outlined,
          color: AppColors.forest,
          borderColor: const Color(0xFFCFC7B6),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HireWorkersScreen())),
        ),
        const SizedBox(height: 10),
        OutlineActionButton(
          label: 'Register worker',
          height: 54,
          icon: Icons.add,
          color: AppColors.forest,
          borderColor: const Color(0xFFCFC7B6),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AddWorkerScreen())),
        ),
      ],
    );
  }
}
