import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'crop_plan_screen.dart';
import 'health_map_screen.dart';
import 'manager_performance_screen.dart';
import 'seasonal_calendar_screen.dart';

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
                        Kicker('${p.loc} — ${p.acres} acres', track: .16),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // The active tab's 1.5px rule sits *over* the strip's hairline
            // (`margin-bottom:-1px`), so the hairline is painted behind it. The
            // strip scrolls sideways, as `overflow-x:auto` in the mock.
            Stack(
              children: [
                const Positioned(bottom: 0, left: 0, right: 0, child: ThinDivider()),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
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
              ],
            ),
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
        child: Text(label.toUpperCase(), style: AppText.kicker(color: on ? AppColors.ink : AppColors.faint, size: 9.5, letterSpacing: .16)),
      ),
    );
  }

  List<Widget> _overview(Parcel p) {
    return [
      Container(
        height: 150,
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
                  child: Text('SATELLITE — UPDATED 2H AGO',
                      style: AppText.kicker(color: _band, size: 8.5, letterSpacing: .16)),
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      Container(
        color: AppColors.line,
        padding: const EdgeInsets.all(1),
        child: Column(
          children: [
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: _statBox('Crop', p.crop)),
                const SizedBox(width: 1),
                Expanded(child: _statBox('Soil', p.soil)),
              ]),
            ),
            const SizedBox(height: 1),
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: _statBox('NDVI', p.ndvi.toStringAsFixed(2), color: p.ndviColor)),
                const SizedBox(width: 1),
                Expanded(child: _statBox('Irrigation', 'Canal')),
              ]),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      PrimaryButton(label: 'Open crop-health map', height: 52, fontSize: 10, track: .22, onTap: _openHealth),
      if (SampleData.cropSchedules.containsKey(p.crop))
        _CropPlanActiveRow(
          crop: p.crop,
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => SeasonalCalendarScreen(crop: p.crop, parcel: p))),
        )
      else
        _NoCropPlanCard(
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => CropPlanScreen(parcel: p))),
        ),
    ];
  }

  Widget _statBox(String label, String value, {Color color = AppColors.ink}) {
    return Container(
      color: AppColors.card,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Kicker(label, size: 8.5, track: .16),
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
            // `padding:13px 20px` on an intrinsic-width button — not a
            // full-width action bar.
            OutlinedButton(
              onPressed: _openHealth,
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: AppColors.hair),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text('OPEN HEALTH MAP',
                  style: AppText.kicker(color: AppColors.forest, size: 9.5, letterSpacing: .2)),
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _history() {
    return SampleData.parcelHistory
        .map((h) => Container(
              padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 2),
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
                        Kicker(h.d, size: 10.5, track: .1),
                      ],
                    ),
                  ),
                ],
              ),
            ))
        .toList();
  }

  List<Widget> _managers() {
    final p = widget.parcel;
    final id = SampleData.parcelManagerId[p.name];
    final mgr = SampleData.managers.firstWhere(
      (m) => m.id == id,
      orElse: () => SampleData.managers.first,
    );
    final activity = SampleData.parcelActivity[p.name] ??
        const [HistoryEntry(t: 'No recent activity', d: '—')];
    return [
      const Kicker('Manager for this parcel', size: 9, track: .2),
      const SizedBox(height: 10),
      InkWell(
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => ManagerPerformanceScreen(manager: mgr))),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                child: Center(child: Text(mgr.initials, style: AppText.serif(size: 14))),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(mgr.name, style: AppText.serif(size: 19, height: 1.1)),
                    const SizedBox(height: 3),
                    Text('${mgr.exp} · rating ${mgr.rating.toStringAsFixed(1)}'.toUpperCase(),
                        style: AppText.kicker(size: 9, letterSpacing: .12)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 14, color: Color(0xFFC3CBC4)),
            ],
          ),
        ),
      ),
      const SizedBox(height: 22),
      const SectionHeaderRow(title: 'Activity in this field', titleSize: 20),
      const SizedBox(height: 4),
      ...activity.map((a) => Container(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 2),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.brass),
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(a.t, style: AppText.sans(size: 13, weight: FontWeight.w600)),
                      const SizedBox(height: 3),
                      Kicker(a.d, size: 9, track: .1),
                    ],
                  ),
                ),
              ],
            ),
          )),
    ];
  }
}

/// Overview affordance shown when the parcel's crop already has a seasonal
/// schedule — links straight to that crop's calendar.
class _CropPlanActiveRow extends StatelessWidget {
  final String crop;
  final VoidCallback onTap;
  const _CropPlanActiveRow({required this.crop, required this.onTap});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          decoration: BoxDecoration(border: Border.all(color: AppColors.hair), borderRadius: BorderRadius.circular(3)),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Kicker('Crop plan active', color: AppColors.brass, size: 8.5, track: .18),
                    const SizedBox(height: 3),
                    Text('View $crop calendar', style: AppText.serif(size: 18)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              const Icon(Icons.chevron_right, size: 15, color: Color(0xFFC3CBC4)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Overview empty state for a parcel whose crop has no seasonal plan.
class _NoCropPlanCard extends StatelessWidget {
  final VoidCallback onTap;
  const _NoCropPlanCard({required this.onTap});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: DashedBox(
        background: AppColors.card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Kicker('No crop plan yet', color: AppColors.amber, size: 8.5, track: .18),
            const SizedBox(height: 6),
            Text(
              "This parcel has no seasonal plan. Get an AI recommendation matched to its soil and this season's prices.",
              style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.55),
            ),
            const SizedBox(height: 12),
            PrimaryButton(
              label: 'Get AI crop plan',
              height: 48,
              fontSize: 10,
              track: .22,
              onTap: onTap,
            ),
          ],
        ),
      ),
    );
  }
}

/// `#EDE7D6` — the band colour used for the satellite banner's label and rule.
const _band = Color(0xFFEDE7D6);

/// The banner's two crossed hatches:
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
