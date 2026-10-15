import 'package:latlong2/latlong.dart';

/// A place found by the parcel map's search (`/api/v1/places`).
///
/// [kind] is coarse on purpose — `city`, `village`, `region`, `road` or
/// `landmark` — enough to pick an icon and how far to zoom.
class PlaceResult {
  final String name;

  /// Where it is, most specific first: "Kot Addu District, Punjab".
  final String subtitle;
  final String kind;
  final double lat;
  final double lon;

  /// The village or town it is in (or is), and its district without the word
  /// "District" — together they make the parcel's location text.
  final String? area;
  final String? district;

  /// Its extent, when it has one: a district should fill the view, a mosque not.
  final ({double south, double west, double north, double east})? bbox;

  const PlaceResult({
    required this.name,
    required this.lat,
    required this.lon,
    this.subtitle = '',
    this.kind = 'landmark',
    this.area,
    this.district,
    this.bbox,
  });

  LatLng get point => LatLng(lat, lon);

  /// "Alipur, Islamabad" — what the parcel's location field is filled with.
  /// The district is what crop plans and weather read from it.
  String get locationLabel {
    final parts = <String>[];
    for (final p in [area ?? name, district]) {
      final s = (p ?? '').trim();
      if (s.isNotEmpty && !parts.any((x) => x.toLowerCase() == s.toLowerCase())) parts.add(s);
    }
    return parts.join(', ');
  }

  factory PlaceResult.fromJson(Map<String, dynamic> j) {
    final b = j['bbox'];
    return PlaceResult(
      name: '${j['name'] ?? ''}',
      subtitle: '${j['subtitle'] ?? ''}',
      kind: '${j['kind'] ?? 'landmark'}',
      lat: _d(j['lat']) ?? 0,
      lon: _d(j['lon']) ?? 0,
      area: j['area'] as String?,
      district: j['district'] as String?,
      bbox: b is Map &&
              _d(b['south']) != null &&
              _d(b['west']) != null &&
              _d(b['north']) != null &&
              _d(b['east']) != null
          ? (
              south: _d(b['south'])!,
              west: _d(b['west'])!,
              north: _d(b['north'])!,
              east: _d(b['east'])!,
            )
          : null,
    );
  }

  /// Coordinates typed or pasted instead of a name, so a point from WhatsApp or
  /// Google Maps can be jumped to with no network at all. Understands
  ///   `33.6844, 73.0479` · `33.6844 73.0479`
  ///   `https://www.google.com/maps/@33.6844,73.0479,15z`
  ///   `https://maps.google.com/?q=33.6844,73.0479` (also `ll=`, `query=`)
  /// Returns null for anything else, or for a point that is not on Earth.
  static PlaceResult? parseCoordinates(String input) {
    final s = input.trim();
    if (s.isEmpty) return null;

    const num = r'(-?\d{1,3}(?:\.\d+)?)';
    final patterns = [
      RegExp('@$num,\\s*$num'),
      RegExp('[?&](?:q|ll|query|center)=$num(?:,|%2C)\\s*$num', caseSensitive: false),
      RegExp('^$num\\s*[,\\s]\\s*$num\$'),
    ];
    for (final re in patterns) {
      final m = re.firstMatch(s);
      if (m == null) continue;
      final lat = double.tryParse(m.group(1)!);
      final lon = double.tryParse(m.group(2)!);
      if (lat == null || lon == null || lat.abs() > 90 || lon.abs() > 180) return null;
      final label = '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}';
      return PlaceResult(name: label, subtitle: 'Coordinates', kind: 'point', lat: lat, lon: lon);
    }
    return null;
  }
}

double? _d(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
