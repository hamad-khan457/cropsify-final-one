import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'crop_plan_screen.dart';

/// Lists only the parcels whose crop has no seasonal schedule yet — the entry
/// point into the AI crop-plan recommendation flow.
class PlanPickerScreen extends StatelessWidget {
  const PlanPickerScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final unplanned = SampleData.parcels
        .where((p) => !SampleData.cropSchedules.containsKey(p.crop))
        .toList();

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'AI crop plan'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Text('Parcels without a seasonal plan. Choose one to see AI crop recommendations.',
                      style: AppText.sans(size: 13, color: AppColors.body, weight: FontWeight.w400, height: 1.6)),
                  const SizedBox(height: 8),
                  if (unplanned.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 56, horizontal: 10),
                      child: Column(
                        children: [
                          Text('All parcels have a plan', style: AppText.serif(size: 22, color: AppColors.muted)),
                          const SizedBox(height: 6),
                          Text('Every parcel already has a seasonal crop plan.',
                              textAlign: TextAlign.center,
                              style: AppText.sans(size: 12, color: const Color(0xFFA7ADA2), weight: FontWeight.w400)),
                        ],
                      ),
                    ),
                  ...unplanned.map((p) => _UnplannedParcelCard(parcel: p)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UnplannedParcelCard extends StatelessWidget {
  final Parcel parcel;
  const _UnplannedParcelCard({required this.parcel});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => CropPlanScreen(parcel: parcel))),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 2),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(parcel.name, style: AppText.serif(size: 23, height: 1.2)),
                      const SizedBox(height: 6),
                      Kicker('${parcel.loc} — ${parcel.soil}', size: 10.5, track: .14),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('${parcel.acres}', style: AppText.serif(size: 24, color: AppColors.forest, height: 1)),
                    const SizedBox(height: 4),
                    Text('ACRES',
                        style: AppText.kicker(color: const Color(0xFFA7ADA2), size: 8, letterSpacing: .16)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('NO PLAN YET', style: AppText.kicker(color: AppColors.amber, size: 8.5, letterSpacing: .16)),
                const SizedBox(width: 8),
                Container(width: 14, height: 1, color: AppColors.line2),
                const SizedBox(width: 8),
                Text('RECOMMEND CROPS ›',
                    style: AppText.kicker(color: AppColors.brass, size: 8.5, letterSpacing: .16)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
