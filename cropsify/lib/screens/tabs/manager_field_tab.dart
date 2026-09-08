import 'package:flutter/material.dart';
import '../../data/sample_data.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../crop_scan_screen.dart';
import '../health_map_screen.dart';
import '../irrigation_screen.dart';
import '../weather_screen.dart';

class ManagerFieldTab extends StatelessWidget {
  const ManagerFieldTab({super.key});
  @override
  Widget build(BuildContext context) {
    final grid = SampleData.heatGrid.expand((row) => row).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        const Kicker('Chak 12 North'),
        const SizedBox(height: 9),
        Text('Field', style: AppText.serif(size: 31, height: 1.16)),
        const SizedBox(height: 20),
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
            InkWell(
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HealthMapScreen())),
              child: Text('Full map', style: AppText.kicker(color: AppColors.brass, size: 9)),
            ),
          ],
        ),
        const SizedBox(height: 26),
        Container(
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line))),
          child: Row(
            children: [
              _stat('0.72', 'NDVI', AppColors.moss, right: true),
              _stat('0.58', 'NDMI', AppColors.slate, right: true),
              _stat('34°', 'Temp', AppColors.amber),
            ],
          ),
        ),
        const SizedBox(height: 30),
        const SectionHeaderRow(title: 'Tools'),
        const SizedBox(height: 14),
        Container(
          color: AppColors.line,
          child: Row(
            children: [
              _tool(context, 'Crop scan', Icons.center_focus_weak, () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CropScanScreen()))),
              _tool(context, 'Irrigation', Icons.water_drop_outlined, () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const IrrigationScreen()))),
              _tool(context, 'Weather', Icons.wb_sunny_outlined, () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WeatherScreen()))),
            ],
          ),
        ),
      ],
    );
  }

  Widget _legend(String label, Color color) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Row(
        children: [
          Container(width: 12, height: 8, color: color),
          const SizedBox(width: 6),
          Text(label.toUpperCase(), style: AppText.kicker(size: 8.5)),
        ],
      ),
    );
  }

  Widget _stat(String value, String label, Color color, {bool right = false}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: right ? const BoxDecoration(border: Border(right: BorderSide(color: AppColors.line))) : null,
        alignment: Alignment.center,
        child: Column(
          children: [
            Text(value, style: AppText.serif(size: 22, color: color)),
            const SizedBox(height: 4),
            Kicker(label, size: 8),
          ],
        ),
      ),
    );
  }

  Widget _tool(BuildContext context, String label, IconData icon, VoidCallback onTap) {
    return Expanded(
      child: Container(
        color: AppColors.card,
        margin: const EdgeInsets.only(right: 1),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 8),
            child: Column(
              children: [
                Icon(icon, size: 20, color: AppColors.forest),
                const SizedBox(height: 11),
                Text(label.toUpperCase(), textAlign: TextAlign.center, style: AppText.kicker(color: AppColors.moss, size: 8.5, letterSpacing: .8)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
