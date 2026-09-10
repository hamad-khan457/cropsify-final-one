import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../theme.dart';
import '../widgets/common.dart';

class HealthMapScreen extends StatefulWidget {
  const HealthMapScreen({super.key});
  @override
  State<HealthMapScreen> createState() => _HealthMapScreenState();
}

class _HealthMapScreenState extends State<HealthMapScreen> {
  String layer = 'ndvi';

  @override
  Widget build(BuildContext context) {
    final grid = SampleData.heatGrid.expand((row) => row.map((v) => layer == 'ndmi' ? (v - 0.12).clamp(0.2, 1.0) : v)).toList();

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
                      Text('Crop-health map', style: AppText.serif(size: 22)),
                      const SizedBox(height: 3),
                      const Kicker('Green Acres — Bahawalpur', size: 9, track: .16),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(border: Border.all(color: AppColors.line)),
                    child: Row(
                      children: [
                        Expanded(child: _layerBtn('Vegetation', 'ndvi')),
                        const SizedBox(width: 6),
                        Expanded(child: _layerBtn('Moisture', 'ndmi')),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    color: const Color(0xFF2A3D30),
                    padding: const EdgeInsets.all(3),
                    child: GridView.count(
                      crossAxisCount: 6,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisSpacing: 3,
                      mainAxisSpacing: 3,
                      children: grid.map((v) => Container(color: SampleData.heatColor(v))).toList(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      _legend('Low', AppColors.clay),
                      _legend('Mid', AppColors.amber),
                      _legend('Healthy', AppColors.moss),
                      const Spacer(),
                      Text('SENTINEL-2 · 2H AGO', style: AppText.kicker(size: 8.5, letterSpacing: .1)),
                    ],
                  ),
                  const SizedBox(height: 22),
                  const SectionHeaderRowLite(title: 'Flagged anomalies'),
                  const SizedBox(height: 4),
                  ...SampleData.anomalies.map((a) => Container(
                        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
                        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(a.zone, style: AppText.serif(size: 18)),
                                Text(a.sev.toUpperCase(),
                                    style: AppText.kicker(color: a.tone, size: 8.5, letterSpacing: .18)),
                              ],
                            ),
                            const SizedBox(height: 9),
                            Row(
                              children: [
                                Text(a.area, style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
                                const SizedBox(width: 18),
                                Text.rich(TextSpan(
                                  style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400),
                                  children: [
                                    const TextSpan(text: 'NDVI '),
                                    TextSpan(text: a.ndvi.toStringAsFixed(2), style: TextStyle(color: a.tone, fontWeight: FontWeight.w600)),
                                  ],
                                )),
                                const SizedBox(width: 18),
                                Text(a.cause, style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400)),
                              ],
                            ),
                            const SizedBox(height: 11),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.check_circle_outline, size: 12, color: AppColors.brassDeep),
                                const SizedBox(width: 7),
                                Text('Investigation task created'.toUpperCase(),
                                    style: AppText.kicker(color: AppColors.brassDeep, size: 8.5, letterSpacing: .16)),
                              ],
                            ),
                          ],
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

  Widget _layerBtn(String label, String id) {
    final on = layer == id;
    return InkWell(
      onTap: () => setState(() => layer = id),
      child: Container(
        height: 38,
        color: on ? AppColors.forest : Colors.transparent,
        alignment: Alignment.center,
        child: Text(label.toUpperCase(),
            style: AppText.kicker(color: on ? AppColors.cream : AppColors.muted, size: 9.5, letterSpacing: .14)),
      ),
    );
  }

  Widget _legend(String label, Color color) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Row(
        children: [
          Container(width: 12, height: 8, color: color),
          const SizedBox(width: 8),
          Text(label.toUpperCase(), style: AppText.kicker(size: 8.5, letterSpacing: .1)),
        ],
      ),
    );
  }
}

class SectionHeaderRowLite extends StatelessWidget {
  final String title;
  const SectionHeaderRowLite({super.key, required this.title});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(bottom: 12),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.ink))),
      child: Text(title, style: AppText.serif(size: 22)),
    );
  }
}
