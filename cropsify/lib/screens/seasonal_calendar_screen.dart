import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../theme.dart';
import '../widgets/common.dart';

class SeasonalCalendarScreen extends StatelessWidget {
  final String crop;
  const SeasonalCalendarScreen({super.key, this.crop = 'Sugarcane'});
  @override
  Widget build(BuildContext context) {
    final stages = SampleData.cropSchedules[crop] ?? SampleData.cropSchedules['Wheat']!;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: 'Seasonal calendar', subtitle: crop),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Text('Generated from your parcel\'s soil, this season\'s weather outlook, and $crop growth stages.',
                      style: AppText.sans(size: 13, color: AppColors.muted, weight: FontWeight.w400, height: 1.6)),
                  const SizedBox(height: 22),
                  ...stages.asMap().entries.map((e) {
                    final i = e.key;
                    final s = e.value;
                    final done = s.$3 == 'done';
                    final active = s.$3 == 'active';
                    final color = done ? AppColors.moss : (active ? AppColors.brass : AppColors.faint);
                    return IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Column(
                            children: [
                              Container(
                                width: 12,
                                height: 12,
                                margin: const EdgeInsets.only(top: 4),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: done || active ? color : Colors.transparent,
                                  border: Border.all(color: color, width: 1.4),
                                ),
                              ),
                              if (i < stages.length - 1) Expanded(child: Container(width: 1.4, color: AppColors.line2)),
                            ],
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 26),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(s.$3.toUpperCase(), style: AppText.kicker(color: color, size: 8.5)),
                                  const SizedBox(height: 6),
                                  Text(s.$1, style: AppText.serif(size: 21, height: 1.2)),
                                  const SizedBox(height: 4),
                                  Text(s.$2, style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400)),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
