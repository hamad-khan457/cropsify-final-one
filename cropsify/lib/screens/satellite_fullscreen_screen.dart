import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../data/models/satellite_model.dart';
import '../manager_theme.dart';
import '../widgets/manager_ui.dart';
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
                padding: const EdgeInsets.fromLTRB(MShape.gutter, 8, MShape.gutter, 0),
                child: Row(
                  children: [
                    MIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: 'Back',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: MColors.card,
                          borderRadius: MShape.r(999),
                          boxShadow: MShape.iconButtonShadow,
                        ),
                        child: Row(children: [
                          const Icon(Icons.satellite_alt_rounded, size: 16, color: MColors.forest),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${widget.parcelName} · Sentinel-2 · ${widget.scene.acquiredOn}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MText.secondary(color: MColors.ink, weight: FontWeight.w600),
                            ),
                          ),
                        ]),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: MShape.gutter,
            right: MShape.gutter,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: MCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MSegmented<String>(
                        options: const ['ndvi', 'ndmi'],
                        value: layer,
                        label: (l) => l == 'ndvi' ? 'Vegetation · NDVI' : 'Moisture · NDMI',
                        onChanged: (l) => setState(() => layer = l),
                      ),
                      const SizedBox(height: 10),
                      _Swatches(layer: layer, health: h),
                      const SizedBox(height: 8),
                      Text(
                        'Colours: the ${widget.scene.acquiredOn} Sentinel-2 pass, one square per '
                        '${widget.scene.pixelSizeM} m pixel. Outlined: stressed zones, bold when confirmed. '
                        'Photo underneath: Esri World Imagery, a different date — for orientation only.',
                        style: MText.pill(color: MColors.muted, weight: FontWeight.w400).copyWith(fontSize: 11),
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
}

/// The colour key. The colours are the map's own, so they stay as they are.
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
      spacing: 10,
      runSpacing: 6,
      children: [
        for (final (label, color) in items)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 14,
              height: 10,
              decoration: BoxDecoration(color: color, borderRadius: MShape.r(3)),
            ),
            if (label.isNotEmpty) ...[
              const SizedBox(width: 5),
              Text(label, style: MText.pill(color: MColors.body)),
            ],
          ]),
      ],
    );
  }
}
