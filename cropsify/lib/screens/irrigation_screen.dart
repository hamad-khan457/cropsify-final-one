import 'package:flutter/material.dart';
import '../theme.dart';
import '../widgets/common.dart';

class IrrigationScreen extends StatelessWidget {
  const IrrigationScreen({super.key});

  static const _plan = [
    ('Mon', 'Chak 12 North', true),
    ('Tue', '—', false),
    ('Wed', 'Kot Addu Field', true),
    ('Thu', '—', false),
    ('Fri', 'Riverside Block', true),
    ('Sat', '—', false),
    ('Sun', 'Green Acres', true),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: 'Irrigation', subtitle: 'Weekly plan'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  ..._plan.map((r) => Container(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                        child: Row(
                          children: [
                            SizedBox(width: 44, child: Text(r.$1.toUpperCase(), style: AppText.kicker(size: 9))),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(r.$2, style: AppText.sans(size: 13.5, weight: FontWeight.w600, color: r.$3 ? AppColors.ink : AppColors.faint)),
                            ),
                            if (r.$3) Icon(Icons.water_drop_outlined, size: 16, color: AppColors.slate),
                          ],
                        ),
                      )),
                  const SizedBox(height: 22),
                  Kicker('Soil moisture — Chak 12 North'),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(child: ProgressLine(pct: .62, color: AppColors.slate, track: const Color(0xFFE7E1D3), thickness: 2)),
                      const SizedBox(width: 12),
                      Text('62%', style: AppText.serif(size: 16, color: AppColors.slate)),
                    ],
                  ),
                  const SizedBox(height: 22),
                  PrimaryButton(label: 'Assign worker to next cycle', height: 56, onTap: () {
                    showToast(context, 'Assigned to Rashid Ali');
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
