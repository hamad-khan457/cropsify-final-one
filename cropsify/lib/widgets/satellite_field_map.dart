import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../data/models/satellite_model.dart';
import '../theme.dart';

/// A parcel's Sentinel-2 pass drawn over a real satellite photo of the ground.
///
/// Four layers, bottom to top: ESRI World Imagery (what the field looks like),
/// one translucent square per measured pixel coloured by NDVI or NDMI, the
/// parcel boundary, and the stressed zones the server clustered — confirmed ones
/// in a heavier line, each with its number.
///
/// The photo is context only: it is a different date and source from the pass,
/// so nothing is measured from it. Every coloured square is a value the server's
/// satellite agent computed; nothing here is computed on the phone.
class SatelliteFieldMap extends StatelessWidget {
  final SatelliteScene scene;
  final List<SatelliteZone> zones;
  final SatelliteHealth health;

  /// `ndvi` or `ndmi`.
  final String layer;

  /// The parcel's drawn boundary. Empty draws the map without it.
  final List<LatLng> boundary;

  /// Pan and pinch-zoom. Off for the small previews, which open full screen on tap.
  final bool interactive;

  /// How strongly the index colours cover the photo.
  final double overlayOpacity;

  final VoidCallback? onTap;

  /// Off in widget tests, which have no network: a tile request there fails the
  /// test rather than showing the backdrop.
  static bool loadImagery = true;

  const SatelliteFieldMap({
    super.key,
    required this.scene,
    required this.zones,
    required this.health,
    this.layer = 'ndvi',
    this.boundary = const [],
    this.interactive = false,
    this.overlayOpacity = .62,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bounds = _bounds();
    if (bounds == null) return const ColoredBox(color: satelliteBackdrop);

    final map = FlutterMap(
      options: MapOptions(
        backgroundColor: satelliteBackdrop,
        initialCameraFit: CameraFit.bounds(
          bounds: bounds,
          padding: EdgeInsets.all(interactive ? 36 : 12),
        ),
        minZoom: 3,
        maxZoom: 20,
        interactionOptions: InteractionOptions(
          flags: interactive ? InteractiveFlag.all & ~InteractiveFlag.rotate : InteractiveFlag.none,
        ),
      ),
      children: [
        if (loadImagery)
          TileLayer(
            urlTemplate: satelliteImageryUrl,
            userAgentPackageName: satelliteUserAgent,
            maxNativeZoom: 17,
            maxZoom: 20,
          ),
        _PixelLayer(
          pixels: scene.pixels,
          pixelSizeM: scene.pixelSizeM,
          color: (p) => (layer == 'ndmi' ? ndmiColor(p.ndmi) : ndviColor(p.ndvi, health))
              .withOpacity(overlayOpacity),
        ),
        if (boundary.length >= 3)
          PolygonLayer(polygons: [
            Polygon(points: boundary, borderColor: AppColors.cream, borderStrokeWidth: 1.6),
          ]),
        PolygonLayer(polygons: [
          for (final z in zones)
            for (final ring in z.rings)
              if (ring.length >= 3)
                Polygon(
                  points: [for (final pt in ring) LatLng(pt[1], pt[0])],
                  borderColor: z.confirmed ? Colors.white : Colors.white.withOpacity(.6),
                  borderStrokeWidth: z.confirmed ? 2.6 : 1.3,
                ),
        ]),
        MarkerLayer(markers: [
          for (final z in zones)
            Marker(
              point: LatLng(z.lat, z.lng),
              width: 24,
              height: 24,
              child: _ZoneBadge(no: z.zoneNo, color: z.confirmed ? z.severityColor : AppColors.muted),
            ),
        ]),
      ],
    );

    if (interactive) return map;
    // A preview: the whole map is one tap target, and gestures do not reach it.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AbsorbPointer(child: map),
    );
  }

  /// Everything measured or drawn, so the camera frames the whole parcel.
  LatLngBounds? _bounds() {
    final pts = <LatLng>[
      ...boundary,
      for (final p in scene.pixels) LatLng(p.lat, p.lon),
    ];
    if (pts.isEmpty) return null;
    final b = LatLngBounds.fromPoints(pts);
    // Half a pixel of margin around the outermost pixel centres.
    final dLat = scene.pixelSizeM / 2 / _mPerLat;
    final dLon = scene.pixelSizeM / 2 / (_mPerLat * math.cos(b.center.latitude * math.pi / 180));
    return LatLngBounds(
      LatLng(b.south - dLat, b.west - dLon),
      LatLng(b.north + dLat, b.east + dLon),
    );
  }
}

/// ESRI World Imagery: satellite photos with no API key, as on the add-parcel map.
const satelliteImageryUrl =
    'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
const satelliteUserAgent = 'com.cropsify.cropsify';

/// Behind the tiles while they load, or where none exist.
const satelliteBackdrop = Color(0xFF2A3D30);

const _mPerLat = 111320.0;

// ═══════════════════════════════════════════════════════════════════════════
// Colour scales
// ═══════════════════════════════════════════════════════════════════════════

const ndviDeep = Color(0xFF8A3F31);
const ndviLow = Color(0xFFB9785F);
const ndviMid = Color(0xFFC9A55C);
const ndviFair = Color(0xFF7C9A6E);
const ndviGood = Color(0xFF3E5A46);
const ndmiWet = Color(0xFF8FA6AE);
const ndmiWetter = Color(0xFF3C5764);

/// NDVI bands use the server's own thresholds, so the map and the zone rule agree.
Color ndviColor(double v, SatelliteHealth h) {
  if (v < 0.2) return ndviDeep;
  if (v < h.stressedBelow) return ndviLow;
  if (v < h.healthyFrom) return ndviMid;
  if (v < 0.75) return ndviFair;
  return ndviGood;
}

/// NDMI: below 0 is the dry-canopy signature the server's water-stress rule uses.
Color ndmiColor(double? v) {
  if (v == null) return AppColors.stone;
  if (v < -0.1) return ndviDeep;
  if (v < 0) return ndviLow;
  if (v < 0.1) return ndviMid;
  if (v < 0.25) return ndmiWet;
  return ndmiWetter;
}

// ═══════════════════════════════════════════════════════════════════════════
// Layers
// ═══════════════════════════════════════════════════════════════════════════

/// One square per pixel, painted on a single canvas — a parcel can carry
/// thousands of pixels, far too many to be a widget each.
class _PixelLayer extends StatelessWidget {
  final List<SatellitePixel> pixels;
  final int pixelSizeM;
  final Color Function(SatellitePixel) color;
  const _PixelLayer({required this.pixels, required this.pixelSizeM, required this.color});

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    return MobileLayerTransformer(
      child: CustomPaint(
        size: Size.infinite,
        painter: _PixelPainter(camera: camera, pixels: pixels, pixelSizeM: pixelSizeM, color: color),
      ),
    );
  }
}

class _PixelPainter extends CustomPainter {
  final MapCamera camera;
  final List<SatellitePixel> pixels;
  final int pixelSizeM;
  final Color Function(SatellitePixel) color;
  _PixelPainter({required this.camera, required this.pixels, required this.pixelSizeM, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (pixels.isEmpty) return;
    final dLat = pixelSizeM / 2 / _mPerLat;
    final dLon = pixelSizeM / 2 / (_mPerLat * math.cos(pixels.first.lat * math.pi / 180));
    final fill = Paint()..style = PaintingStyle.fill;
    for (final p in pixels) {
      final nw = camera.getOffsetFromOrigin(LatLng(p.lat + dLat, p.lon - dLon));
      final se = camera.getOffsetFromOrigin(LatLng(p.lat - dLat, p.lon + dLon));
      fill.color = color(p);
      // A hair oversized so neighbours meet without seams.
      canvas.drawRect(Rect.fromPoints(nw, se).inflate(.3), fill);
    }
  }

  @override
  bool shouldRepaint(_PixelPainter old) => true; // the camera moves every frame of a pan
}

class _ZoneBadge extends StatelessWidget {
  final int no;
  final Color color;
  const _ZoneBadge({required this.no, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 1.5),
      ),
      child: Text('$no', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
    );
  }
}
