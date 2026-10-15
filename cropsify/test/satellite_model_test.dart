import 'package:cropsify/data/models/satellite_model.dart';
import 'package:flutter_test/flutter_test.dart';

import 'satellite_fixture.dart';

void main() {
  group('SatelliteHealth.fromJson', () {
    test('reads the scene, with decimals that arrive as strings', () {
      final h = SatelliteHealth.fromJson(healthJson());
      expect(h.hasData, isTrue);
      expect(h.monitoringStatus, 'ok');
      expect(h.scene!.ndviMean, closeTo(0.07, 1e-9));
      expect(h.scene!.stressedPct, closeTo(98.82, 1e-9));
      expect(h.ageDays, 1);
      expect(h.stale, isFalse);
      expect(h.stressedBelow, 0.4);
      expect(h.limitations, hasLength(1));
    });

    test('keeps the pass date as the server wrote it, never shifted by a timezone', () {
      final h = SatelliteHealth.fromJson(healthJson());
      expect(h.scene!.acquiredOn, '2026-10-06');
      expect(h.latestPassOn, '2026-10-06');
    });

    test('pixels come from positional rows; a malformed row is dropped', () {
      final px = SatelliteHealth.fromJson(healthJson()).scene!.pixels;
      expect(px, hasLength(3));
      expect(px[0].lon, 73.080076);
      expect(px[0].lat, 31.420006);
      expect(px[0].ndvi, 0.034);
      expect(px[0].ndmi, -0.104);
      expect(px[1].ndmi, isNull);
      expect(px[2].ndvi, 0.5);
    });

    test('a zone keeps its numbers, its task badge and only its outer ring', () {
      final z = SatelliteHealth.fromJson(healthJson()).zones.single;
      expect(z.areaHa, closeTo(0.64, 1e-9));
      expect(z.areaLabel, '0.64 ha · 1.58 acres');
      expect(z.ndviDropPct, closeTo(82.52, 1e-9));
      expect(z.investigationTask, isTrue);
      expect(z.assignedToName, 'Bilal');
      expect(z.causeLabel, 'Likely water stress');
      // The hole is not a second patch: only each polygon's outer ring is drawn.
      expect(z.rings, hasLength(1));
      expect(z.rings.single.first, [73.0, 33.6]);
    });

    test('a parcel never monitored has no scene and says why', () {
      final h = SatelliteHealth.fromJson({
        'parcelId': 'p2',
        'hasData': false,
        'monitoring': null,
        'scene': null,
        'latest_pass': null,
        'age_days': null,
        'stale': false,
        'zones': <dynamic>[],
        'thresholds': {'stressed_below': 0.4, 'healthy_from': 0.6},
        'limitations': ["Draw this parcel's boundary to start satellite monitoring."],
      });
      expect(h.hasData, isFalse);
      expect(h.scene, isNull);
      expect(h.monitoringStatus, isNull);
      expect(h.zones, isEmpty);
      expect(h.limitations.single, contains('boundary'));
    });
  });

  test('an unconfirmed zone does not claim a task', () {
    final json = healthJson();
    final zone = (json['zones'] as List).single as Map<String, dynamic>;
    zone
      ..['confirmed'] = false
      ..['investigation_task'] = false
      ..['task_status'] = null
      ..['assigned_to_name'] = null
      ..['action_taken'] = null;
    final z = SatelliteHealth.fromJson(json).zones.single;
    expect(z.confirmed, isFalse);
    expect(z.investigationTask, isFalse);
    expect(SatelliteHealth.fromJson(json).confirmedZones, isEmpty);
  });

  test('a cloudy history row is marked cloudy', () {
    final s = SatelliteScene.fromJson({
      'id': 's2',
      'acquired_on': '2026-10-01',
      'status': 'cloudy',
      'cloud_pct': '87.50',
      'pixel_size_m': 10,
      'pixel_count': 52,
      'ndvi_mean': null,
    });
    expect(s.isCloudy, isTrue);
    expect(s.cloudPct, 87.5);
    expect(s.pixels, isEmpty);
  });
}
