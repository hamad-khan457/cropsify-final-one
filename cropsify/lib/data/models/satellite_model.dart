import 'package:flutter/material.dart';

import '../../theme.dart';

/// Satellite crop health for one parcel — `GET /satellite/parcels/:id`.
///
/// Everything here was measured by the scheduled satellite agent from a real
/// Sentinel-2 pass; the app never computes an index itself. What it must carry
/// through unchanged is the server's honesty: the pass date, the cloud share,
/// whether the map is stale, and the `limitations` the server attached. A map
/// without those is a claim about today made with evidence from last month.

class SatelliteHealth {
  final String parcelId;

  /// False until the first usable pass has been stored. The screen says why
  /// (no boundary, not yet run, only cloudy passes) from [limitations].
  final bool hasData;

  /// 'pending' | 'ok' | 'retry'; null when the agent has never reached the parcel.
  final String? monitoringStatus;
  final DateTime? lastSuccessAt;

  /// The latest *usable* pass — what the map shows.
  final SatelliteScene? scene;

  /// The latest pass of any kind. Newer than [scene] when that pass was cloudy.
  final String? latestPassOn;
  final String? latestPassStatus;
  final double? latestPassCloudPct;

  final int? ageDays;
  final bool stale;
  final List<SatelliteZone> zones;
  final double stressedBelow;
  final double healthyFrom;

  /// Server-written, in display order. Always non-empty: the 10 m pixel limit
  /// applies to every map.
  final List<String> limitations;

  const SatelliteHealth({
    required this.parcelId,
    required this.hasData,
    required this.zones,
    required this.limitations,
    this.monitoringStatus,
    this.lastSuccessAt,
    this.scene,
    this.latestPassOn,
    this.latestPassStatus,
    this.latestPassCloudPct,
    this.ageDays,
    this.stale = false,
    this.stressedBelow = 0.4,
    this.healthyFrom = 0.6,
  });

  factory SatelliteHealth.fromJson(Map<String, dynamic> j) {
    final monitoring = j['monitoring'] is Map ? (j['monitoring'] as Map).cast<String, dynamic>() : null;
    final latest = j['latest_pass'] is Map ? (j['latest_pass'] as Map).cast<String, dynamic>() : null;
    final thresholds = j['thresholds'] is Map ? (j['thresholds'] as Map).cast<String, dynamic>() : null;
    final zones = j['zones'];
    final limitations = j['limitations'];
    return SatelliteHealth(
      parcelId: '${j['parcelId']}',
      hasData: j['hasData'] == true,
      monitoringStatus: monitoring?['status'] as String?,
      lastSuccessAt: _date(monitoring?['last_success_at']),
      scene: j['scene'] is Map
          ? SatelliteScene.fromJson((j['scene'] as Map).cast<String, dynamic>())
          : null,
      latestPassOn: latest?['acquired_on'] as String?,
      latestPassStatus: latest?['status'] as String?,
      latestPassCloudPct: _d(latest?['cloud_pct']),
      ageDays: _i(j['age_days']),
      stale: j['stale'] == true,
      zones: zones is List
          ? zones.whereType<Map>().map((z) => SatelliteZone.fromJson(z.cast<String, dynamic>())).toList()
          : const [],
      stressedBelow: _d(thresholds?['stressed_below']) ?? 0.4,
      healthyFrom: _d(thresholds?['healthy_from']) ?? 0.6,
      limitations: limitations is List ? limitations.map((l) => '$l').toList() : const [],
    );
  }

  /// Zones that raised (or joined) an investigation, first.
  List<SatelliteZone> get confirmedZones => zones.where((z) => z.confirmed).toList();
}

/// One Sentinel-2 pass over the parcel.
class SatelliteScene {
  final String id;

  /// The satellite's date, 'YYYY-MM-DD' — kept as the server's string so it is
  /// never shifted a day by a timezone conversion.
  final String acquiredOn;

  /// 'usable' | 'cloudy'
  final String status;
  final double? cloudPct;
  final int pixelSizeM;
  final int pixelCount;
  final double? ndviMean;
  final double? ndviMin;
  final double? ndviMax;
  final double? ndmiMean;
  final double? stressedPct;

  /// Empty when the request asked for `pixels=false`, and for history rows.
  final List<SatellitePixel> pixels;

  const SatelliteScene({
    required this.id,
    required this.acquiredOn,
    required this.status,
    required this.pixelSizeM,
    required this.pixelCount,
    this.cloudPct,
    this.ndviMean,
    this.ndviMin,
    this.ndviMax,
    this.ndmiMean,
    this.stressedPct,
    this.pixels = const [],
  });

  factory SatelliteScene.fromJson(Map<String, dynamic> j) {
    final pixels = j['pixels'];
    return SatelliteScene(
      id: '${j['id']}',
      acquiredOn: '${j['acquired_on']}',
      status: j['status'] as String? ?? 'usable',
      cloudPct: _d(j['cloud_pct']),
      pixelSizeM: _i(j['pixel_size_m']) ?? 10,
      pixelCount: _i(j['pixel_count']) ?? 0,
      ndviMean: _d(j['ndvi_mean']),
      ndviMin: _d(j['ndvi_min']),
      ndviMax: _d(j['ndvi_max']),
      ndmiMean: _d(j['ndmi_mean']),
      stressedPct: _d(j['stressed_pct']),
      pixels: pixels is List
          ? pixels.whereType<List>().map(SatellitePixel.fromList).whereType<SatellitePixel>().toList()
          : const [],
    );
  }

  bool get isCloudy => status == 'cloudy';
}

/// One 10 m (or coarser, for very large parcels) pixel centre.
class SatellitePixel {
  final double lon;
  final double lat;
  final double ndvi;

  /// Null when the moisture bands had no data at this pixel.
  final double? ndmi;

  const SatellitePixel(this.lon, this.lat, this.ndvi, this.ndmi);

  /// From the server's compact `[lon, lat, ndvi, ndmi]`. Null for a malformed row.
  static SatellitePixel? fromList(List row) {
    if (row.length < 3) return null;
    final lon = _d(row[0]);
    final lat = _d(row[1]);
    final ndvi = _d(row[2]);
    if (lon == null || lat == null || ndvi == null) return null;
    return SatellitePixel(lon, lat, ndvi, row.length > 3 ? _d(row[3]) : null);
  }
}

/// A clustered patch of stressed pixels (FR3.2–FR3.4).
class SatelliteZone {
  final String id;
  final int zoneNo;
  final double lat;
  final double lng;
  final double areaHa;
  final double meanNdvi;
  final double? meanNdmi;
  final double? prevMeanNdvi;
  final String? prevAcquiredOn;
  final double? ndviDropPct;
  final double? restMeanNdvi;

  /// 'critical' | 'high' | 'medium'
  final String severity;

  /// 'water_stress' | 'rapid_decline' | 'low_vigour'
  final String likelyCause;

  /// Whether the zone stood out enough to act on. Unconfirmed zones are drawn
  /// but raise nothing, and [confirmation] says why.
  final bool confirmed;
  final String confirmation;
  final String mapsUrl;

  /// True only when a task really exists — not when one was meant to.
  final bool investigationTask;
  final String? taskTitle;
  final String? taskStatus;
  final String? assignedToName;
  final String? actionTaken;

  /// Outer rings of the zone outline, each a list of [lon, lat].
  final List<List<List<double>>> rings;

  const SatelliteZone({
    required this.id,
    required this.zoneNo,
    required this.lat,
    required this.lng,
    required this.areaHa,
    required this.meanNdvi,
    required this.severity,
    required this.likelyCause,
    required this.confirmed,
    required this.confirmation,
    required this.mapsUrl,
    required this.investigationTask,
    this.meanNdmi,
    this.prevMeanNdvi,
    this.prevAcquiredOn,
    this.ndviDropPct,
    this.restMeanNdvi,
    this.taskTitle,
    this.taskStatus,
    this.assignedToName,
    this.actionTaken,
    this.rings = const [],
  });

  factory SatelliteZone.fromJson(Map<String, dynamic> j) => SatelliteZone(
        id: '${j['id']}',
        zoneNo: _i(j['zone_no']) ?? 0,
        lat: _d(j['lat']) ?? 0,
        lng: _d(j['lng']) ?? 0,
        areaHa: _d(j['area_ha']) ?? 0,
        meanNdvi: _d(j['mean_ndvi']) ?? 0,
        meanNdmi: _d(j['mean_ndmi']),
        prevMeanNdvi: _d(j['prev_mean_ndvi']),
        prevAcquiredOn: j['prev_acquired_on'] as String?,
        ndviDropPct: _d(j['ndvi_drop_pct']),
        restMeanNdvi: _d(j['rest_mean_ndvi']),
        severity: j['severity'] as String? ?? 'medium',
        likelyCause: j['likely_cause'] as String? ?? 'low_vigour',
        confirmed: j['confirmed'] == true,
        confirmation: j['confirmation'] as String? ?? '',
        mapsUrl: j['maps_url'] as String? ?? '',
        investigationTask: j['investigation_task'] == true,
        taskTitle: j['task_title'] as String?,
        taskStatus: j['task_status'] as String?,
        assignedToName: j['assigned_to_name'] as String?,
        actionTaken: j['action_taken'] as String?,
        rings: _outerRings(j['boundary']),
      );

  String get causeLabel => switch (likelyCause) {
        'water_stress' => 'Likely water stress',
        'rapid_decline' => 'Rapid decline — pest or disease?',
        _ => 'Weak growth',
      };

  Color get severityColor => switch (severity) {
        'critical' => AppColors.clay,
        'high' => AppColors.brassDeep,
        _ => AppColors.amber,
      };

  /// Hectares and acres, because landowners think in acres and the SRS in hectares.
  String get areaLabel => '${areaHa.toStringAsFixed(2)} ha · ${(areaHa * 2.47105).toStringAsFixed(2)} acres';
}

/// GeoJSON (Multi)Polygon → its outer rings as [lon, lat] lists.
List<List<List<double>>> _outerRings(dynamic g) {
  if (g is! Map) return const [];
  final coords = g['coordinates'];
  if (coords is! List) return const [];
  final polygons = g['type'] == 'Polygon' ? [coords] : coords;
  final out = <List<List<double>>>[];
  for (final poly in polygons) {
    if (poly is! List || poly.isEmpty || poly.first is! List) continue;
    final ring = <List<double>>[];
    for (final p in poly.first as List) {
      if (p is List && p.length >= 2) {
        final lon = _d(p[0]);
        final lat = _d(p[1]);
        if (lon != null && lat != null) ring.add([lon, lat]);
      }
    }
    if (ring.length >= 3) out.add(ring);
  }
  return out;
}

double? _d(dynamic v) => v == null ? null : double.tryParse(v.toString());
int? _i(dynamic v) => v == null ? null : int.tryParse(v.toString());
DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();
