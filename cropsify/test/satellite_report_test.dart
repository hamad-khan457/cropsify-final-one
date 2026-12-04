import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:cropsify/data/models/satellite_model.dart';
import 'package:cropsify/screens/satellite_report.dart';

import 'satellite_fixture.dart';

SatelliteScene _pass(String on, double? ndvi, {double? ndmi, double? stressed, bool cloudy = false}) =>
    SatelliteScene.fromJson({
      'id': on, 'acquired_on': on, 'status': cloudy ? 'cloudy' : 'usable', 'cloud_pct': cloudy ? 90 : 0,
      'pixel_size_m': 10, 'pixel_count': 10, 'ndvi_mean': ndvi, 'ndmi_mean': ndmi, 'stressed_pct': stressed,
    });

SatelliteHealth _health({required SatelliteScene scene, bool withZone = false}) {
  final j = healthJson(withZone: withZone);
  j['scene'] = {
    'id': scene.id, 'acquired_on': scene.acquiredOn, 'status': 'usable', 'cloud_pct': 0,
    'pixel_size_m': 10, 'pixel_count': 10, 'ndvi_mean': scene.ndviMean,
    'ndmi_mean': scene.ndmiMean, 'stressed_pct': scene.stressedPct,
  };
  return SatelliteHealth.fromJson(j);
}

void main() {
  test('a falling field: greenness, moisture and stressed area each get one line', () {
    final now = _pass('2026-11-20', 0.48, ndmi: -0.05, stressed: 30);
    final before = _pass('2026-11-10', 0.62, ndmi: 0.08, stressed: 8);
    final r = SatelliteReport.from(_health(scene: now), [now, before]);

    expect(r.headline, 'Crop greenness is falling.');
    expect(r.changes.map((c) => c.tone), [ChangeTone.worse, ChangeTone.worse, ChangeTone.worse]);
    expect(r.changes.first.text, 'Greenness fell since 10 Nov (0.62 → 0.48).');
    expect(r.lede, contains('against 8% on 10 Nov'));
    // No confirmed zone, so the actions come from the trend, not a patch.
    expect(r.actions.first, contains('review the irrigation schedule'));
  });

  test('small moves are "unchanged", and nothing to do says so', () {
    final now = _pass('2026-11-20', 0.71, ndmi: 0.20, stressed: 4);
    final before = _pass('2026-11-10', 0.69, ndmi: 0.18, stressed: 3);
    final r = SatelliteReport.from(_health(scene: now), [now, before]);

    expect(r.headline, 'The field is holding steady.');
    expect(r.changes.every((c) => c.tone == ChangeTone.same), isTrue);
    expect(r.actions, ['Nothing to fix — keep the current routine.']);
  });

  test('a confirmed zone turns into an action and the headline counts it', () {
    final now = _pass('2026-10-06', 0.5);
    final before = _pass('2026-09-20', 0.4);
    final r = SatelliteReport.from(_health(scene: now, withZone: true), [now, before]);

    expect(r.headline, 'The crop is greening up, with one patch to check.');
    expect(r.actions, ['Check that irrigation reaches zone 1.']);
  });

  test('only the last five clear passes are charted, oldest first, cloudy ones counted', () {
    final passes = [
      _pass('2026-11-30', 0.6),
      _pass('2026-11-25', null, cloudy: true),
      _pass('2026-11-20', 0.50),
      _pass('2026-11-15', 0.55),
      _pass('2026-11-10', 0.5),
      _pass('2026-11-05', 0.45),
      _pass('2026-10-31', 0.4),
    ];
    final r = SatelliteReport.from(_health(scene: passes.first), passes);

    expect(r.recent.map((s) => s.acquiredOn),
        ['2026-11-05', '2026-11-10', '2026-11-15', '2026-11-20', '2026-11-30']);
    expect(r.cloudySkipped, 1);
    // The comparison skips the cloudy pass and uses the last clear one.
    expect(r.changes.first.text, contains('since 20 Nov'));
  });

  test('shortDate and whereInField', () {
    expect(shortDate('2026-10-06'), '6 Oct');
    expect(shortDate('not a date'), 'not a date');

    const box = [LatLng(0, 0), LatLng(0, 3), LatLng(3, 3), LatLng(3, 0)];
    expect(whereInField(2.9, 2.9, box), 'North-east');
    expect(whereInField(1.5, 1.5, box), 'Centre');
    expect(whereInField(0.1, 1.5, box), 'South');
    expect(whereInField(1.5, 0.1, box), 'West');
    expect(whereInField(9, 9, box), isNull);
    expect(whereInField(1, 1, const []), isNull);
  });
}
