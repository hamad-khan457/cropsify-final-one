import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:cropsify/data/models/parcel_model.dart';
import 'package:cropsify/models.dart';

void main() {
  group('polygonAcres', () {
    test('a 100 m square near Multan is ~2.47 acres', () {
      const lat = 30.1575, lng = 71.5249;
      const dLat = 100 / 111195.0; // metres per degree of latitude
      const dLng = dLat / 0.86442; // cos(30.1575°)
      const square = [
        LatLng(lat, lng),
        LatLng(lat, lng + dLng),
        LatLng(lat + dLat, lng + dLng),
        LatLng(lat + dLat, lng),
      ];
      expect(polygonAcres(square), closeTo(2.471, 0.01));
      // Winding direction must not matter.
      expect(polygonAcres(square.reversed.toList()), closeTo(2.471, 0.01));
    });

    test('fewer than three points has no area', () {
      expect(polygonAcres(const [LatLng(30, 71), LatLng(30.1, 71.1)]), 0);
    });
  });

  group('parseNpk', () {
    test('accepts dash, slash and space separators', () {
      for (final s in ['120-60-60', '120/60/60', '120 60 60', ' 120 - 60 - 60 ']) {
        final v = parseNpk(s)!;
        expect([v.n, v.p, v.k], [120, 60, 60]);
      }
    });

    test('rejects anything that is not three numbers', () {
      expect(parseNpk('120-60'), isNull);
      expect(parseNpk('a-b-c'), isNull);
      expect(parseNpk(''), isNull);
    });
  });

  test('ParcelModel parses pg DECIMAL strings and maps to the view model', () {
    final m = ParcelModel.fromJson({
      'id': 'b7c1',
      'name': 'Chak 45 South',
      'location': 'Multan District, Punjab',
      'area_acres': '12.640',
      'soil_type': 'clay-loam',
      'ph_level': '7.20',
      'irrigation': 'tubewell',
      'coordinates': [
        {'lat': 30.1, 'lng': 71.5},
        {'lat': 30.2, 'lng': 71.5},
        {'lat': 30.2, 'lng': 71.6},
      ],
      'active_crop': null,
      'ndvi_score': null,
      'created_at': '2026-09-13T08:00:00.000Z',
    });
    expect(m.areaAcres, 12.64);
    expect(m.phLevel, 7.2);
    expect(m.coordinates, hasLength(3));

    final p = m.toParcel();
    expect(p.acres, 13);
    expect(p.loc, 'Multan District');
    expect(p.soil, 'Clay loam');
    expect(p.crop, 'Unplanned');
    expect(p.status, ParcelStatus.healthy);
  });
}
