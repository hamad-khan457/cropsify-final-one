import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'crop_plan_screen.dart';

class PlanPickerScreen extends StatelessWidget {
  const PlanPickerScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: 'Choose a parcel', subtitle: 'AI crop plan'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Text('Pick a parcel to generate a ranked crop plan for the coming season.',
                      style: AppText.sans(size: 13, color: AppColors.muted, weight: FontWeight.w400, height: 1.6)),
                  const SizedBox(height: 18),
                  ...SampleData.parcels.map((p) => InkWell(
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CropPlanScreen(parcel: p))),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(p.name, style: AppText.serif(size: 20, height: 1.2)),
                                    const SizedBox(height: 4),
                                    Kicker('${p.loc} — ${p.acres} ac — ${p.soil}', size: 10),
                                  ],
                                ),
                              ),
                              const Icon(Icons.chevron_right, size: 17, color: Color(0xFFC3CBC4)),
                            ],
                          ),
                        ),
                      )),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
