import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../../models.dart';

/// A parcel as the backend stores it (`/api/v1/parcels`).
///
/// Rows come back in snake_case, and PostgreSQL DECIMAL columns arrive as
/// strings through the pg driver, so every number goes through [_d].
class ParcelModel {
  final String id;
  final String name;
  final String? location;
  final double? areaAcres;
  final String? soilType;
  final double? phLevel;
  final double? nitrogen;
  final double? phosphorus;
  final double? potassium;
  final String? irrigation;
  final List<LatLng> coordinates;
  final String? activeCrop;
  final double? ndviScore;
  final DateTime? createdAt;

  /// Past seasons on this land. Only `GET /parcels/:id` returns it — a list row
  /// leaves it empty, so a screen showing history has to fetch the detail.
  final List<CropSeason> cropHistory;

  const ParcelModel({
    required this.id,
    required this.name,
    this.location,
    this.areaAcres,
    this.soilType,
    this.phLevel,
    this.nitrogen,
    this.phosphorus,
    this.potassium,
    this.irrigation,
    this.coordinates = const [],
    this.activeCrop,
    this.ndviScore,
    this.createdAt,
    this.cropHistory = const [],
  });

  factory ParcelModel.fromJson(Map<String, dynamic> j) {
    final raw = j['coordinates'];
    final coords = <LatLng>[];
    if (raw is List) {
      for (final c in raw.whereType<Map>()) {
        final lat = _d(c['lat']);
        final lng = _d(c['lng']);
        if (lat != null && lng != null) coords.add(LatLng(lat, lng));
      }
    }
    return ParcelModel(
      id: '${j['id']}',
      name: j['name'] as String? ?? '',
      location: j['location'] as String?,
      areaAcres: _d(j['area_acres']),
      soilType: j['soil_type'] as String?,
      phLevel: _d(j['ph_level']),
      nitrogen: _d(j['nitrogen']),
      phosphorus: _d(j['phosphorus']),
      potassium: _d(j['potassium']),
      irrigation: j['irrigation'] as String?,
      coordinates: coords,
      activeCrop: j['active_crop'] as String?,
      ndviScore: _d(j['ndvi_score']),
      createdAt: DateTime.tryParse('${j['created_at']}'),
      cropHistory: (j['crop_history'] as List? ?? const [])
          .whereType<Map>()
          .map((h) => CropSeason.fromJson(h.cast<String, dynamic>()))
          .toList(),
    );
  }

  static double? _d(dynamic v) => v == null ? null : double.tryParse(v.toString());

  /// True when this came from a list row, where `crop_history` is not selected.
  /// Distinct from "this land has no history": the screen must not print
  /// "first season" for a parcel it simply has not fetched in full.
  bool get historyLoaded => cropHistory.isNotEmpty;

  /// The view model the existing portfolio / detail screens render.
  Parcel toParcel() {
    final ndvi = ndviScore ?? 0;
    return Parcel(
      id: id,
      name: name,
      loc: (location == null || location!.isEmpty) ? '—' : location!.split(',').first.trim(),
      acres: (areaAcres ?? 0).round(),
      crop: activeCrop ?? 'Unplanned',
      soil: soilLabel(soilType),
      ndvi: ndvi,
      status: ndviScore == null || ndvi >= 0.6
          ? ParcelStatus.healthy
          : ndvi >= 0.5
              ? ParcelStatus.watch
              : ParcelStatus.stressed,
    );
  }

  // ── Backend enums ↔ the labels the screens show ────────────────────────────

  /// UI label → `soilType` accepted by parcel.validators.js.
  static const soilCodes = {
    'Loam': 'loamy',
    'Clay loam': 'clay-loam',
    'Sandy loam': 'sandy-loam',
    'Silt': 'silt',
    'Clay': 'clay',
    'Sandy': 'sandy',
  };

  /// UI label → `irrigation` accepted by parcel.validators.js.
  static const irrigationCodes = {
    'Canal': 'canal',
    'Tube-well': 'tubewell',
    'Rain-fed': 'rainwater',
    'Drip': 'drip',
    'Sprinkler': 'sprinkler',
  };

  static String soilLabel(String? code) =>
      soilCodes.entries.where((e) => e.value == code).map((e) => e.key).firstOrNull ?? '—';

  static String irrigationLabel(String? code) =>
      irrigationCodes.entries.where((e) => e.value == code).map((e) => e.key).firstOrNull ??
      (code == 'other' ? 'Other' : '—');
}

/// Parses "120-60-60", "120/60/60" or "120 60 60" into N, P, K (kg/acre).
/// Returns null when the text is not three non-negative numbers.
({double n, double p, double k})? parseNpk(String text) {
  final parts = text
      .trim()
      .split(RegExp(r'[\s,/\-:]+'))
      .where((s) => s.isNotEmpty)
      .map(double.tryParse)
      .toList();
  if (parts.length != 3 || parts.any((v) => v == null || v < 0)) return null;
  return (n: parts[0]!, p: parts[1]!, k: parts[2]!);
}

/// Area of a lat/lng polygon in acres.
///
/// Projects the ring onto a local equirectangular plane around its mean
/// latitude, then applies the shoelace formula. For field-sized parcels the
/// error is well under 0.1%.
double polygonAcres(List<LatLng> ring) {
  if (ring.length < 3) return 0;
  const earthRadius = 6371008.8; // metres
  const sqMetresPerAcre = 4046.8564224;
  final lat0 = ring.map((p) => p.latitude).reduce((a, b) => a + b) / ring.length;
  final kx = earthRadius * math.cos(lat0 * math.pi / 180) * math.pi / 180;
  const ky = earthRadius * math.pi / 180;

  var twiceArea = 0.0;
  for (var i = 0; i < ring.length; i++) {
    final a = ring[i];
    final b = ring[(i + 1) % ring.length];
    twiceArea += (a.longitude * kx) * (b.latitude * ky) - (b.longitude * kx) * (a.latitude * ky);
  }
  return twiceArea.abs() / 2 / sqMetresPerAcre;
}

/// One recorded season on a parcel (`crop_history`).
class CropSeason {
  final String id;
  final String cropName;
  final String? season;
  final int? year;
  final double? yieldMds;
  final String? notes;

  const CropSeason({
    required this.id,
    required this.cropName,
    this.season,
    this.year,
    this.yieldMds,
    this.notes,
  });

  factory CropSeason.fromJson(Map<String, dynamic> j) => CropSeason(
        id: '${j['id']}',
        cropName: j['crop_name'] as String? ?? '',
        season: j['season'] as String?,
        year: j['year'] is int ? j['year'] as int : int.tryParse('${j['year']}'),
        // DECIMAL arrives as a String through the pg driver.
        yieldMds: j['yield_mds'] == null ? null : double.tryParse('${j['yield_mds']}'),
        notes: j['notes'] as String?,
      );

  /// "Rabi 2025" / "2025" / "Season not recorded" — never a fabricated date.
  String get label {
    if (season != null && year != null) return '$season $year';
    if (year != null) return '$year';
    return season ?? 'Season not recorded';
  }

  String get yieldLabel =>
      yieldMds == null ? 'Yield not recorded' : '${yieldMds!.toStringAsFixed(0)} maunds';
}
