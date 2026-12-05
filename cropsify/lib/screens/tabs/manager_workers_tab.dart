import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../manager_theme.dart';
import '../../models.dart';
import '../../state/app_state.dart';
import '../../widgets/manager_ui.dart';
import '../add_worker_screen.dart';
import '../hire_workers_screen.dart';
import '../worker_detail_screen.dart';
import '../worker_wages_screen.dart';

/// Avatar tints, cycled so neighbouring rows are easy to tell apart.
const _avatarTones = [MTone.leaf, MTone.slate, MTone.brass];

class ManagerWorkersTab extends StatelessWidget {
  const ManagerWorkersTab({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final workers = app.workers;
    final present = workers.where((w) => w.present).length;
    // Present first, so the morning roll call reads top-down.
    final ordered = [...workers.where((w) => w.present), ...workers.where((w) => !w.present)];

    void open(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    void hire() => open(const HireWorkersScreen());
    void register() => open(const AddWorkerScreen());

    return ListView(
      padding: mTabPadding(context),
      children: [
        MScreenHeading(kicker: '$present of ${workers.length} present', title: 'Worker roster'),
        mGap,
        if (workers.isEmpty)
          MEmptyState(
            icon: Icons.person_outline,
            tone: MTone.slate,
            message: 'No workers on your parcels yet.',
            actions: [
              MPrimaryButton(label: 'Hire in your region', compact: true, onTap: hire),
              MSecondaryButton(label: 'Register worker', compact: true, onTap: register),
            ],
          )
        else ...[
          MCard(
            child: Row(
              children: [
                SizedBox(
                  width: 84,
                  height: 84,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox.expand(
                        child: CircularProgressIndicator(
                          value: workers.isEmpty ? 0 : present / workers.length,
                          strokeWidth: 10,
                          strokeCap: StrokeCap.round,
                          backgroundColor: MColors.track,
                          color: MColors.barGood,
                          semanticsLabel: '$present of ${workers.length} present',
                        ),
                      ),
                      Text('$present/${workers.length}', style: MText.figure(size: 20)),
                    ],
                  ),
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Present today', style: MText.cardTitle()),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          MPill('$present present', tone: MTone.leaf),
                          MPill('${workers.length - present} absent', tone: MTone.neutral),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          mGap,
          Row(
            children: [
              Expanded(child: MPrimaryButton(label: 'Hire in your region', icon: Icons.search, onTap: hire)),
              const SizedBox(width: 10),
              Expanded(child: MSecondaryButton(label: 'Register worker', icon: Icons.add, onTap: register)),
            ],
          ),
          const SizedBox(height: 10),
          // Ask the landowner to pay the crew for the days they worked.
          MSecondaryButton(
            label: 'Workers’ wages',
            icon: Icons.payments_outlined,
            onTap: () => open(const WageRequestsScreen()),
          ),
          mGap,
          const MSectionLabel('Today'),
          const SizedBox(height: 8),
          for (var i = 0; i < ordered.length; i++) ...[
            _WorkerRow(worker: ordered[i], tone: _avatarTones[i % _avatarTones.length]),
            const SizedBox(height: 10),
          ],
        ],
      ],
    );
  }
}

class _WorkerRow extends StatelessWidget {
  final Worker worker;
  final MTone tone;
  const _WorkerRow({required this.worker, required this.tone});

  @override
  Widget build(BuildContext context) {
    final w = worker;
    final present = w.present;
    return MCard(
      radius: MShape.tile,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      // Absent rows step back.
      color: present ? MColors.card : MColors.quiet,
      outlined: !present,
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => WorkerDetailScreen(worker: w))),
      child: Row(
        children: [
          MAvatar(w.initials, tone: present ? tone : MTone.neutral),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(w.name,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.body(weight: FontWeight.w600)),
                Text('${w.role} — ${w.gps}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.secondary()),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              MPill(present ? 'Present' : 'Absent', tone: present ? MTone.leaf : MTone.neutral),
              if (present && w.checkIn.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(w.checkIn, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
