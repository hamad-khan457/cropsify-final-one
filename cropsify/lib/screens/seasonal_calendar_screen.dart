import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// The dated season plan for a crop, reached from a parcel that already has a
/// plan or after accepting an AI recommendation.
class SeasonalCalendarScreen extends StatelessWidget {
  final String crop;
  final Parcel? parcel;
  const SeasonalCalendarScreen({super.key, this.crop = 'Sugarcane', this.parcel});

  @override
  Widget build(BuildContext context) {
    final schedule = SampleData.cropSchedules[crop] ?? SampleData.cropSchedules['Sugarcane']!;
    final p = parcel;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(
              title: '$crop calendar',
              subtitle: p == null ? null : '${p.name} · ${p.acres} ac',
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Container(
                    decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line)),
                    ),
                    child: Row(
                      children: [
                        _stat('Cycle length', schedule.duration, AppColors.ink),
                        _stat('Harvest', schedule.harvest, AppColors.clay, left: true),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  const Kicker('Full schedule', size: 9, track: .2),
                  const SizedBox(height: 6),
                  const SizedBox(height: 8),
                  ...schedule.rows.asMap().entries.map((e) {
                    final last = e.key == schedule.rows.length - 1;
                    final r = e.value;
                    return IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // The rail sits under the dot centre; the last stage
                          // is marked in clay rather than brass.
                          SizedBox(
                            width: 9,
                            child: Column(
                              children: [
                                Container(
                                  width: 9,
                                  height: 9,
                                  margin: const EdgeInsets.only(top: 3),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: last ? AppColors.clay : AppColors.brass,
                                    border: Border.all(color: AppColors.paper, width: 2),
                                  ),
                                ),
                                // The rail runs the length of the block and
                                // stops 6px short of its foot.
                                Expanded(
                                  child: Container(
                                    width: 1,
                                    margin: EdgeInsets.only(bottom: last ? 6 : 0),
                                    color: AppColors.line2,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 22),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Kicker(r.date, size: 8.5, track: .14, color: AppColors.brass),
                                  const SizedBox(height: 3),
                                  Text(r.stage, style: AppText.serif(size: 19, height: 1.2)),
                                  const SizedBox(height: 3),
                                  Text(r.note,
                                      style: AppText.sans(
                                          size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.5)),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 8),
                  PrimaryButton(
                    label: 'Confirm & save calendar',
                    height: 54,
                    track: .22,
                    onTap: () {
                      showToast(context, 'Seasonal calendar saved');
                      Navigator.of(context).popUntil((r) => r.isFirst);
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String label, String value, Color color, {bool left = false}) {
    return Expanded(
      child: Container(
        padding: EdgeInsets.fromLTRB(left ? 14 : 0, 16, 0, 16),
        decoration: left
            ? const BoxDecoration(border: Border(left: BorderSide(color: AppColors.line)))
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Kicker(label, size: 8, track: .14),
            const SizedBox(height: 4),
            Text(value, style: AppText.serif(size: 20, color: color, height: 1.2)),
          ],
        ),
      ),
    );
  }
}
