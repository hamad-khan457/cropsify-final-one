import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../data/sample_data.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../crop_scan_screen.dart';
import '../irrigation_screen.dart';
import '../weather_screen.dart';

/// `#EDE7D6` — the band colour used for the satellite panel's badge and rule.
const _band = Color(0xFFEDE7D6);

class ManagerFieldTab extends StatelessWidget {
  const ManagerFieldTab({super.key});

  @override
  Widget build(BuildContext context) {
    const health = SampleData.managerFieldHealth;

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        const Kicker('Monitoring', track: .24),
        const SizedBox(height: 9),
        Text('Field tools', style: AppText.serif(size: 31, height: 1.16)),
        const SizedBox(height: 18),
        // A single 130px satellite panel with the parcel badge sitting inside
        // it at bottom-left — not a heat grid with a caption underneath.
        Container(
          height: 130,
          clipBehavior: Clip.hardEdge,
          decoration: const BoxDecoration(color: Color(0xFF2A3D30)),
          child: Stack(
            children: [
              const Positioned.fill(child: CustomPaint(painter: _SatelliteTexture())),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(border: Border.all(color: _band.withOpacity(.4))),
                    child: Text('${health.parcel} · satellite 2h ago'.toUpperCase(),
                        style: AppText.kicker(color: _band, size: 8.5, letterSpacing: .16)),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line)),
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _stat('Vegetation', health.ndvi.toStringAsFixed(2)),
                _stat('Moisture', health.ndmi.toStringAsFixed(2), left: true),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(health.note,
            style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400, height: 1.55)),
        const SizedBox(height: 20),
        _toolRow(
          Icons.center_focus_weak,
          'Scan crop for disease',
          'CNN diagnosis from a photo',
          () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CropScanScreen())),
          first: true,
        ),
        _toolRow(
          Icons.water_drop_outlined,
          'Plan irrigation',
          'Schedule by soil moisture & weather',
          () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const IrrigationScreen())),
        ),
        _toolRow(
          Icons.wb_sunny_outlined,
          'Weather & spray window',
          'Alerts for your parcels',
          () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WeatherScreen())),
          last: true,
        ),
      ],
    );
  }

  /// Borderless row, hairline-separated: the first sits under an ink rule, the
  /// rest under the lighter line, and the last one closes the block.
  Widget _toolRow(IconData icon, String title, String desc, VoidCallback onTap,
      {bool first = false, bool last = false}) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 2),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: first ? AppColors.ink : AppColors.line),
            bottom: last ? const BorderSide(color: AppColors.line) : BorderSide.none,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: AppColors.forest),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.serif(size: 19)),
                  const SizedBox(height: 2),
                  Text(desc,
                      style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                ],
              ),
            ),
            const SizedBox(width: 14),
            const Icon(Icons.chevron_right, size: 15, color: Color(0xFFC3CBC4)),
          ],
        ),
      ),
    );
  }

  Widget _stat(String label, String value, {bool left = false}) {
    return Expanded(
      child: Container(
        padding: EdgeInsets.fromLTRB(left ? 14 : 0, 14, 0, 14),
        decoration:
            left ? const BoxDecoration(border: Border(left: BorderSide(color: AppColors.line))) : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Kicker(label, size: 8, track: .14),
            const SizedBox(height: 4),
            Text(value, style: AppText.serif(size: 20, color: AppColors.moss, height: 1)),
          ],
        ),
      ),
    );
  }
}

/// The panel's two crossed hatches:
/// `repeating-linear-gradient(50deg, rgba(233,225,205,.14) 0 1px, transparent 1px 22px)`
/// and `(-40deg, rgba(0,0,0,.14) 0 1px, transparent 1px 30px)`, the pair at
/// `opacity:.4`.
class _SatelliteTexture extends CustomPainter {
  const _SatelliteTexture();

  @override
  void paint(Canvas canvas, Size size) {
    _hatch(canvas, size, 50, 22, const Color(0xFFE9E1CD).withOpacity(.14 * .4));
    _hatch(canvas, size, -40, 30, Colors.black.withOpacity(.14 * .4));
  }

  void _hatch(Canvas canvas, Size size, double degrees, double step, Color colour) {
    final paint = Paint()
      ..color = colour
      ..strokeWidth = 1;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(degrees * math.pi / 180);
    final reach = size.width + size.height;
    for (var d = -reach; d < reach; d += step) {
      canvas.drawLine(Offset(-reach, d), Offset(reach, d), paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SatelliteTexture oldDelegate) => false;
}
