import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/api/app_exception.dart';
import '../../data/models/satellite_model.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/form_fields.dart';
import '../../widgets/satellite_field_map.dart';
import '../crop_scan_screen.dart';
import '../health_map_screen.dart';
import '../irrigation_screen.dart';
import '../market_prices_screen.dart';
import '../satellite_fullscreen_screen.dart';
import '../weather_screen.dart';

/// `#EDE7D6` — the band colour used for the satellite panel's badge and rule.
const _band = Color(0xFFEDE7D6);

/// The manager's monitoring tab: the latest Sentinel-2 pass over an assigned
/// parcel, then the field tools.
///
/// Every figure is what the backend's satellite agent measured
/// (`GET /satellite/parcels/:id`, which a manager may read for a parcel they
/// hold). Without a usable pass the panel keeps its hatched placeholder and
/// shows the server's own reason — no boundary, not run yet, only cloud — or
/// that the landowner's plan does not include satellite monitoring. A dash, not
/// a number: an invented NDVI is a number a manager would spend money on.
class ManagerFieldTab extends StatefulWidget {
  const ManagerFieldTab({super.key});

  @override
  State<ManagerFieldTab> createState() => _ManagerFieldTabState();
}

class _ManagerFieldTabState extends State<ManagerFieldTab> {
  /// The chip the manager picked; null follows the first assigned parcel.
  String? _picked;

  /// The parcel the current [_health] / [_error] belong to, or are loading for.
  String? _requested;
  SatelliteHealth? _health;
  String? _error;
  bool _planLimit = false;
  bool _loading = false;

  Future<void> _load(String parcelId) async {
    setState(() {
      _requested = parcelId;
      _health = null;
      _error = null;
      _planLimit = false;
      _loading = true;
    });
    try {
      final h = await context.read<AppState>().satelliteHealth(parcelId);
      if (mounted && _requested == parcelId) setState(() => _health = h);
    } on AppException catch (e) {
      if (mounted && _requested == parcelId) {
        setState(() {
          _error = e.message;
          _planLimit = e.isPlanLimit;
        });
      }
    } finally {
      if (mounted && _requested == parcelId) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final choices = app.parcelChoices;
    final selected = choices.where((c) => c.id == _picked).firstOrNull ?? choices.firstOrNull;
    // Assigned parcels arrive after the shell's first frame, so the load is
    // started from here rather than initState.
    if (selected != null && selected.id != _requested) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && selected.id != _requested) _load(selected.id);
      });
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        const Kicker('Monitoring', track: .24),
        const SizedBox(height: 9),
        Text('Field tools', style: AppText.serif(size: 31, height: 1.16)),
        const SizedBox(height: 18),
        if (choices.length > 1) ...[
          ParcelChips(
            choices: choices,
            selectedId: selected?.id,
            onSelected: (id) => setState(() => _picked = id),
          ),
          const SizedBox(height: 14),
        ],
        _banner(app, selected?.id, selected?.name),
        const SizedBox(height: 16),
        Container(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.ink), bottom: BorderSide(color: AppColors.line)),
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _stat('Vegetation · NDVI', _fixed(_health?.scene?.ndviMean)),
                _stat('Moisture · NDMI', _fixed(_health?.scene?.ndmiMean), left: true),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          _caption(selected == null),
          style: AppText.sans(
              size: 12,
              color: _error != null && !_planLimit ? AppColors.clay : AppColors.muted,
              weight: FontWeight.w400,
              height: 1.55),
        ),
        const SizedBox(height: 20),
        if (selected != null)
          _toolRow(
            Icons.satellite_alt_outlined,
            'Crop-health map',
            'NDVI & moisture layers, stressed zones',
            () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => HealthMapScreen(parcelId: selected.id))),
            first: true,
          ),
        _toolRow(
          Icons.center_focus_weak,
          'Scan crop for disease',
          'CNN diagnosis from a photo',
          () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CropScanScreen())),
          first: selected == null,
        ),
        _toolRow(
          Icons.water_drop_outlined,
          'Plan irrigation',
          'Schedule by soil moisture & weather',
          () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => IrrigationScreen(parcelId: selected?.id))),
        ),
        _toolRow(
          Icons.wb_sunny_outlined,
          'Weather & spray window',
          'Alerts for your parcels',
          () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WeatherScreen())),
        ),
        _toolRow(
          Icons.storefront_outlined,
          'Mandi prices',
          "Today's Punjab market rates",
          () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MarketPricesScreen())),
          last: true,
        ),
      ],
    );
  }

  /// The latest pass over the satellite photo, opening full screen on tap; or
  /// the hatched placeholder, opening the crop-health map, which explains why.
  Widget _banner(AppState app, String? parcelId, String? parcelName) {
    final h = _health;
    final scene = h?.scene;
    final hasMap = h != null && scene != null && scene.pixels.isNotEmpty;
    final name = parcelName ?? 'No parcel assigned';
    final String label;
    if (hasMap) {
      final age = h.ageDays;
      label = 'Satellite NDVI — ${scene.acquiredOn}'
          '${age == null ? '' : age == 0 ? ' · today' : age == 1 ? ' · 1 day ago' : ' · $age days ago'}';
    } else if (parcelId == null) {
      label = name;
    } else if (_loading) {
      label = '$name · loading satellite';
    } else {
      label = '$name · no map yet';
    }
    final boundary = parcelId == null ? null : app.boundaryFor(parcelId);

    return Container(
      height: 150,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: satelliteBackdrop, borderRadius: context.corners.br),
      child: Stack(
        children: [
          Positioned.fill(
            child: hasMap
                ? SatelliteFieldMap(
                    scene: scene,
                    zones: h.zones,
                    health: h,
                    boundary: boundary ?? const [],
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => SatelliteFullscreenScreen(
                        parcelName: name,
                        health: h,
                        scene: scene,
                        boundary: boundary ?? const [],
                      ),
                    )),
                  )
                : GestureDetector(
                    onTap: parcelId == null
                        ? null
                        : () => Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => HealthMapScreen(parcelId: parcelId))),
                    child: const CustomPaint(painter: _SatelliteTexture()),
                  ),
          ),
          IgnorePointer(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Align(
                alignment: Alignment.bottomLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: hasMap ? AppColors.forest.withOpacity(.78) : null,
                    border: Border.all(color: _band.withOpacity(.4)),
                    borderRadius: context.corners.brSmall,
                  ),
                  child: Text(label.toUpperCase(),
                      style: AppText.kicker(color: _band, size: 8.5, letterSpacing: .16)),
                ),
              ),
            ),
          ),
          if (hasMap)
            Positioned(
              top: 10,
              right: 10,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                      color: AppColors.forest.withOpacity(.78), borderRadius: context.corners.brSmall),
                  child: const Icon(Icons.open_in_full, size: 14, color: _band),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// One line under the readings, always the server's account of the map.
  String _caption(bool noParcel) {
    if (noParcel) {
      return 'No parcel is assigned to you yet, so there is no field to monitor. '
          'The tools below work now.';
    }
    if (_planLimit) {
      return 'The landowner’s plan does not include satellite monitoring. '
          'The tools below work now.';
    }
    if (_error != null) return 'Could not load satellite data: $_error';
    final h = _health;
    if (h == null) return 'Loading the latest satellite pass…';
    if (!h.hasData || h.scene == null) {
      return h.limitations.isEmpty ? 'No satellite map yet.' : h.limitations.first;
    }
    final confirmed = h.confirmedZones.length;
    final zones = confirmed == 0
        ? 'No stressed patch large enough to act on in this pass.'
        : '$confirmed stressed ${confirmed == 1 ? 'zone' : 'zones'} flagged — open the crop-health map.';
    // A stale or cloud-lost map says so before anything else.
    return h.limitations.length > 1 ? '$zones ${h.limitations.first}' : zones;
  }

  static String _fixed(double? v) => v == null ? '—' : v.toStringAsFixed(2);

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
