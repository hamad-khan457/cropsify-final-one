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
                      Kicker('${p.name} — ${p.acres} ac — ${p.soil}', size: 9, track: .16),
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
                      style: AppText.sans(size: 13, color: AppColors.body, weight: FontWeight.w400, height: 1.6)),
                  const SizedBox(height: 8),
                  ...SampleData.cropPlan.map((plan) => _PlanCard(
                        p: plan,
                        selected: selectedCrop == plan.crop,
                        onTap: () => setState(() => selectedCrop = plan.crop),
                      )),
                  const SizedBox(height: 18),
                  PrimaryButton(
                      label: selectedCrop == null
                          ? 'Accept plan — build calendar'
                          : 'Accept $selectedCrop — build calendar',
                      height: 54,
                      onTap: () {
                    if (selectedCrop == null) {
                      showToast(context, 'Choose one of the crop plans above first');
                      return;
                    }
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => SeasonalCalendarScreen(crop: selectedCrop!, parcel: p)));
                  }),
                  const SizedBox(height: 8),
                  OutlineActionButton(
                      label: 'Compare all crops',
                      height: 52,
                      color: AppColors.forest,
                      onTap: () => showToast(context, 'Opening full crop comparison…')),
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
        padding: const EdgeInsets.symmetric(vertical: 20),
        // `border-top:2px solid` — brass once the plan is picked.
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: selected ? AppColors.brass : AppColors.line, width: 2),
          ),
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
                    Text(p.num,
                        style: AppText.serif(size: 15, color: selected ? AppColors.brass : AppColors.faint)),
                    const SizedBox(width: 12),
                    Text(p.crop, style: AppText.serif(size: 26)),
                  ],
                ),
                Row(
                  children: [
                    Text('${p.match}% MATCH',
                        style: AppText.kicker(color: AppColors.brassDeep, size: 8.5, letterSpacing: .16)),
                    const SizedBox(width: 10),
                    // A 15px brass ring with a 7px dot that fills once picked.
                    Container(
                      width: 15,
                      height: 15,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.brass),
                      ),
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: selected ? AppColors.brass : Colors.transparent,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(p.price.toUpperCase(), style: AppText.kicker(size: 11, letterSpacing: .1)),
            Container(
              margin: const EdgeInsets.only(top: 16),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line), bottom: BorderSide(color: AppColors.line))),
              child: Row(
                children: [
                  Expanded(child: _stat('Input cost', money(p.cost), AppColors.clay, right: true)),
                  Expanded(child: _stat('Yield', p.yld, AppColors.ink, right: true, indent: true)),
                  Expanded(child: _stat('Profit', money(p.profit), AppColors.moss, indent: true)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String label, String value, Color color, {bool right = false, bool indent = false}) {
    // `padding:13px 0` on the first cell, `13px 0 13px 14px` on the rest.
    return Container(
      padding: EdgeInsets.fromLTRB(indent ? 14 : 0, 13, 0, 13),
      decoration: right ? const BoxDecoration(border: Border(right: BorderSide(color: AppColors.line))) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Kicker(label, size: 8, track: .14),
          const SizedBox(height: 4),
          Text(value, style: AppText.serif(size: 17, color: color)),
        ],
      ),
    );
  }
}
