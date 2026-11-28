import 'package:cropsify/data/models/place_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PlaceResult.fromJson', () {
    test('reads a search row with its box', () {
      final p = PlaceResult.fromJson({
        'name': 'Kot Addu Tehsil',
        'subtitle': 'Kot Addu District, Punjab',
        'kind': 'region',
        'lat': 30.3776,
        'lon': 71.018,
        'area': null,
        'district': 'Kot Addu',
        'bbox': {'south': 30.09, 'west': 70.79, 'north': 30.67, 'east': 71.23},
      });
      expect(p.kind, 'region');
      expect(p.bbox!.north, 30.67);
      expect(p.point.latitude, 30.3776);
    });

    test('a place with no extent has no box', () {
      final p = PlaceResult.fromJson({'name': 'Alipur', 'lat': '33.53', 'lon': '73.07'});
      expect(p.bbox, isNull);
      expect(p.lat, 33.53);
    });

    test('the location label is the place and its district, once each', () {
      expect(
        const PlaceResult(name: 'Alipur', lat: 0, lon: 0, area: 'Alipur', district: 'Islamabad')
            .locationLabel,
        'Alipur, Islamabad',
      );
      expect(
        const PlaceResult(name: 'Multan', lat: 0, lon: 0, area: 'Multan', district: 'Multan')
            .locationLabel,
        'Multan',
      );
      // A mosque is located by the town it is in, not by its own name.
      expect(
        const PlaceResult(
                name: 'Faisal Mosque', lat: 0, lon: 0, area: 'Islamabad', district: null)
            .locationLabel,
        'Islamabad',
      );
    });
  });

  group('PlaceResult.parseCoordinates', () {
    test('plain pairs, with a comma or a space', () {
      expect(PlaceResult.parseCoordinates('33.6844, 73.0479')!.lat, 33.6844);
      expect(PlaceResult.parseCoordinates('33.6844 73.0479')!.lon, 73.0479);
    });

    test('Google Maps links', () {
      final at = PlaceResult.parseCoordinates(
          'https://www.google.com/maps/@33.6844,73.0479,15z?entry=ttu')!;
      expect(at.lat, 33.6844);
      expect(at.lon, 73.0479);
      expect(PlaceResult.parseCoordinates('https://maps.google.com/?q=30.1575,71.5249')!.lat,
          30.1575);
      expect(PlaceResult.parseCoordinates('https://maps.google.com/?ll=30.1575%2C71.5249')!.lon,
          71.5249);
    });

    test('names, half-numbers and points off the Earth are not coordinates', () {
      expect(PlaceResult.parseCoordinates('chak 45'), isNull);
      expect(PlaceResult.parseCoordinates('33.68'), isNull);
      expect(PlaceResult.parseCoordinates('133.6, 73.0'), isNull);
      expect(PlaceResult.parseCoordinates(''), isNull);
    });

    test('a coordinate is marked as a point, for the "Go to" row', () {
      expect(PlaceResult.parseCoordinates('33.6844, 73.0479')!.kind, 'point');
    });
  });
}
