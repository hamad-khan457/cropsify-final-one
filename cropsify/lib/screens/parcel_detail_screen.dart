import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'crop_plan_screen.dart';
import 'health_map_screen.dart';
import 'managers_screen.dart';

class ParcelDetailScreen extends StatefulWidget {
  final Parcel parcel;
  const ParcelDetailScreen({super.key, required this.parcel});
  @override
  State<ParcelDetailScreen> createState() => _ParcelDetailScreenState();
}

class _ParcelDetailScreenState extends State<ParcelDetailScreen> {
  String tab = 'overview';

  void _openHealth() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HealthMapScreen()));

  @override
  Widget build(BuildContext context) {
    final p = widget.parcel;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 14),
              child: Row(
                children: [
                  BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.name, style: AppText.serif(size: 23, height: 1.1)),
                        const SizedBox(height: 4),
                        Kicker('${p.loc} — ${p.acres} acres'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Row(
                children: [
                  _tab('overview', 'Overview'),
                  const SizedBox(width: 24),
                  _tab('health', 'Health'),
                  const SizedBox(width: 24),
                  _tab('history', 'History'),
                  const SizedBox(width: 24),
                  _tab('managers', 'Manager'),
                ],
              ),
            ),
            const ThinDivider(),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(22),
                children: [
                  if (tab == 'overview') ..._overview(p),
                  if (tab == 'health') ..._health(p),
                  if (tab == 'history') ..._history(),
                  if (tab == 'managers') ..._managers(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tab(String id, String label) {
    final on = tab == id;
    return InkWell(
      onTap: () => setState(() => tab = id),
      child: Container(
        padding: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: on ? AppColors.ink : Colors.transparent, width: 1.5))),
        child: Text(label.toUpperCase(), style: AppText.kicker(color: on ? AppColors.ink : AppColors.faint, size: 9.5)),
      ),
    );
  }

  List<Widget> _overview(Parcel p) {
    return [
      Container(
        height: 150,
        decoration: BoxDecoration(color: const Color(0xFF2A3D30), border: Border.all(color: AppColors.line)),
        alignment: Alignment.bottomLeft,
        padding: const EdgeInsets.all(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(border: Border.all(color: Colors.white.withOpacity(.4))),
          child: Text('Satellite — updated 2h ago', style: AppText.kicker(color: AppColors.cream, size: 8.5)),
        ),
      ),
      const SizedBox(height: 18),
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisSpacing: 1,
        mainAxisSpacing: 1,
        childAspectRatio: 2.2,
        children: [
          _statBox('Crop', p.crop),
          _statBox('Soil', p.soil),
          _statBox('NDVI', p.ndvi.toStringAsFixed(2), color: p.ndviColor),
          _statBox('Irrigation', 'Canal'),
        ],
      ),
      const SizedBox(height: 18),
      PrimaryButton(label: 'Open crop-health map', height: 52, onTap: _openHealth),
      const SizedBox(height: 8),
      OutlineActionButton(
        label: 'Request AI crop plan',
        height: 52,
        color: AppColors.forest,
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CropPlanScreen(parcel: p))),
      ),
    ];
  }

  Widget _statBox(String label, String value, {Color color = AppColors.ink}) {
    return Container(
      color: AppColors.card,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Kicker(label, size: 8.5),
          const SizedBox(height: 6),
          Text(value, style: AppText.serif(size: 22, color: color)),
        ],
      ),
    );
  }

  List<Widget> _health(Parcel p) {
    return [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 10),
        child: Column(
          children: [
            const Icon(Icons.show_chart, size: 34, color: AppColors.brass),
            const SizedBox(height: 14),
            Text('Vegetation trend, 30 days', style: AppText.serif(size: 22)),
            const SizedBox(height: 8),
            Text('Open the crop-health map for the full satellite overlay and flagged anomaly zones.',
                textAlign: TextAlign.center, style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.55)),
            const SizedBox(height: 18),
            OutlineActionButton(label: 'Open health map', height: 46, color: AppColors.forest, onTap: _openHealth),
          ],
        ),
      ),
    ];
  }

  List<Widget> _history() {
    return SampleData.parcelHistory
        .map((h) => Container(
              padding: const EdgeInsets.symmetric(vertical: 15),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(width: 7, height: 7, decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.brass)),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(h.t, style: AppText.sans(size: 13, weight: FontWeight.w600)),
                        const SizedBox(height: 3),
                        Kicker(h.d, size: 10.5),
                      ],
                    ),
                  ),
                ],
              ),
            ))
        .toList();
  }

  List<Widget> _managers() {
    return [
      Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
              child: Center(child: Text('I', style: AppText.serif(size: 14))),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Bilal Khan', style: AppText.sans(size: 14.5, weight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text('Agronomy · rating 4.8 · full access', style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      OutlineActionButton(
        label: 'Manage assignments',
        height: 50,
        color: AppColors.forest,
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ManagersScreen())),
      ),
    ];
  }
}
