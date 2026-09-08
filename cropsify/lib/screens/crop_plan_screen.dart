import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'seasonal_calendar_screen.dart';

class CropPlanScreen extends StatefulWidget {
  final Parcel? parcel;
  const CropPlanScreen({super.key, this.parcel});
  @override
  State<CropPlanScreen> createState() => _CropPlanScreenState();
}

class _CropPlanScreenState extends State<CropPlanScreen> {
  String? selectedCrop;

  @override
  Widget build(BuildContext context) {
    final p = widget.parcel ?? SampleData.parcels.firstWhere((e) => e.name == 'Green Acres', orElse: () => SampleData.parcels.first);
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
              child: Row(
                children: [
                  BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('AI crop plan', style: AppText.serif(size: 22)),
                      const SizedBox(height: 3),
                      Kicker('${p.name} — ${p.acres} ac — ${p.soil}'),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Text('Three recommendations, ranked by suitability, this season\'s market prices and projected profit.',
                      style: AppText.sans(size: 13, color: AppColors.muted, weight: FontWeight.w400, height: 1.6)),
                  ...SampleData.cropPlan.map((plan) => _PlanCard(
                        p: plan,
                        selected: selectedCrop == plan.crop,
                        onTap: () => setState(() => selectedCrop = plan.crop),
                      )),
                  const SizedBox(height: 18),
                  PrimaryButton(label: 'Accept plan — build calendar', height: 54, onTap: () {
                    if (selectedCrop == null) {
                      showToast(context, 'Choose one of the crop plans above first');
                      return;
                    }
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => SeasonalCalendarScreen(crop: selectedCrop!)));
                  }),
                  const SizedBox(height: 8),
                  OutlineActionButton(label: 'Compare all crops', height: 52, color: AppColors.forest, onTap: () {}),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  final CropPlanOption p;
  final bool selected;
  final VoidCallback onTap;
  const _PlanCard({required this.p, required this.selected, required this.onTap});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 10),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.ink)),
          color: selected ? AppColors.brassWash : Colors.transparent,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(p.num, style: AppText.serif(size: 15, color: AppColors.brass)),
                    const SizedBox(width: 12),
                    Text(p.crop, style: AppText.serif(size: 26)),
                  ],
                ),
                Row(
                  children: [
                    if (selected) ...[
                      const Icon(Icons.check_circle, size: 15, color: AppColors.forest),
                      const SizedBox(width: 6),
                    ],
                    Text('${p.match}% MATCH', style: AppText.kicker(color: AppColors.brassDeep, size: 8.5)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(p.price.toUpperCase(), style: AppText.kicker(size: 11, letterSpacing: .6)),
            Container(
              margin: const EdgeInsets.only(top: 16),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line), bottom: BorderSide(color: AppColors.line))),
              child: Row(
                children: [
                  Expanded(child: _stat('Input cost', money(p.cost), AppColors.clay, right: true)),
                  Expanded(child: _stat('Yield', p.yld, AppColors.ink, right: true)),
                  Expanded(child: _stat('Profit', money(p.profit), AppColors.moss)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String label, String value, Color color, {bool right = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 4),
      decoration: right ? const BoxDecoration(border: Border(right: BorderSide(color: AppColors.line))) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Kicker(label, size: 8),
          const SizedBox(height: 4),
          Text(value, style: AppText.serif(size: 17, color: color)),
        ],
      ),
    );
  }
}
