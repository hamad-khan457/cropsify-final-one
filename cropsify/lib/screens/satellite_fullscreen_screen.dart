import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../data/models/satellite_model.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/satellite_field_map.dart';

/// The crop-health map full screen: pan and pinch-zoom over the satellite photo,
/// with the pass's NDVI or NDMI on top and the stressed zones outlined.
///
/// Opened from the parcel overview's banner and from the crop-health map. It
/// shows exactly what it is handed — the screen behind it already loaded it.
class SatelliteFullscreenScreen extends StatefulWidget {
  final String parcelName;
  final SatelliteHealth health;
  final SatelliteScene scene;
  final List<LatLng> boundary;
  final String initialLayer;

  const SatelliteFullscreenScreen({
    super.key,
    required this.parcelName,
    required this.health,
    required this.scene,
    this.boundary = const [],
    this.initialLayer = 'ndvi',
  });

  @override
  State<SatelliteFullscreenScreen> createState() => _SatelliteFullscreenScreenState();
}

class _SatelliteFullscreenScreenState extends State<SatelliteFullscreenScreen> {
  late String layer = widget.initialLayer;

  @override
  Widget build(BuildContext context) {
    final h = widget.health;
    return Scaffold(
      backgroundColor: satelliteBackdrop,
      body: Stack(
        children: [
          Positioned.fill(
            child: SatelliteFieldMap(
              scene: widget.scene,
              zones: h.zones,
              health: h,
              layer: layer,
              boundary: widget.boundary,
              interactive: true,
            ),
          ),
          // Every child positioned, so the stack fills the screen rather than
          // shrinking to the header row.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(
                  children: [
                    BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _Panel(
                        child: Text(
                          '${widget.parcelName} · Sentinel-2 · ${widget.scene.acquiredOn}'.toUpperCase(),
                          overflow: TextOverflow.ellipsis,
                          style: AppText.kicker(color: AppColors.cream, size: 9, letterSpacing: .14),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(children: [
                        Expanded(child: _layerBtn('Vegetation · NDVI', 'ndvi')),
                        const SizedBox(width: 6),
                        Expanded(child: _layerBtn('Moisture · NDMI', 'ndmi')),
                      ]),
                      const SizedBox(height: 10),
                      _Swatches(layer: layer, health: h),
                      const SizedBox(height: 8),
                      Text(
                        'Colours: the ${widget.scene.acquiredOn} Sentinel-2 pass, one square per '
                        '${widget.scene.pixelSizeM} m pixel. Outlined: stressed zones, bold when confirmed. '
                        'Photo underneath: Esri World Imagery, a different date — for orientation only.',
                        style: AppText.sans(
                            size: 10.5, color: AppColors.cream.withOpacity(.8), weight: FontWeight.w400, height: 1.4),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _layerBtn(String label, String id) {
    final on = layer == id;
    return InkWell(
      onTap: () => setState(() => layer = id),
      child: Container(
        height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: context.corners.brSmall,
          color: on ? AppColors.cream : Colors.transparent,
          border: Border.all(color: AppColors.cream.withOpacity(.5)),
        ),
        child: Text(label.toUpperCase(),
            style: AppText.kicker(color: on ? AppColors.forest : AppColors.cream, size: 8.5, letterSpacing: .12)),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  final Widget child;
  const _Panel({required this.child});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: AppColors.forest.withOpacity(.86), borderRadius: context.corners.brSmall),
        child: child,
      );
}

class _Swatches extends StatelessWidget {
  final String layer;
  final SatelliteHealth health;
  const _Swatches({required this.layer, required this.health});

  @override
  Widget build(BuildContext context) {
    final items = layer == 'ndmi'
        ? const [('Dry', ndviDeep), ('', ndviLow), ('', ndviMid), ('', ndmiWet), ('Moist', ndmiWetter)]
        : [
            ('< 0.2', ndviDeep),
            ('< ${health.stressedBelow.toStringAsFixed(1)}', ndviLow),
            ('< ${health.healthyFrom.toStringAsFixed(1)}', ndviMid),
            ('', ndviFair),
            ('Healthy', ndviGood),
          ];
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final (label, color) in items)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 12, height: 8, color: color),
            if (label.isNotEmpty) ...[
              const SizedBox(width: 5),
              Text(label.toUpperCase(), style: AppText.kicker(color: AppColors.cream, size: 8, letterSpacing: .08)),
            ],
          ]),
      ],
    );
  }
}
