import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/place_model.dart';

/// Wraps `/places`: search-as-you-type and "what is here" for the parcel map.
///
/// Goes through our own backend rather than straight to the geocoder, like
/// every other call — one place for the User-Agent, the cache and the swap to a
/// different provider.
class PlaceRepository {
  final ApiService _api;
  PlaceRepository([ApiService? api]) : _api = api ?? ApiService();

  /// Places matching a partial query, nearest [lat]/[lon] first when given.
  Future<List<PlaceResult>> search(String query, {double? lat, double? lon}) async {
    final params = <String>[
      'q=${Uri.encodeComponent(query.trim())}',
      if (lat != null && lon != null) ...[
        'lat=${lat.toStringAsFixed(4)}',
        'lon=${lon.toStringAsFixed(4)}',
      ],
    ];
    final res = await _api.authGet('${ApiConfig.placesSearch}?${params.join('&')}');
    final list = (res['data'] as Map<String, dynamic>)['places'] as List? ?? const [];
    return list.map((p) => PlaceResult.fromJson(p as Map<String, dynamic>)).toList();
  }

  /// The named place nearest a point, or null.
  Future<PlaceResult?> reverse(double lat, double lon) async {
    final res = await _api.authGet(
        '${ApiConfig.placesReverse}?lat=${lat.toStringAsFixed(5)}&lon=${lon.toStringAsFixed(5)}');
    final place = (res['data'] as Map<String, dynamic>)['place'];
    return place is Map ? PlaceResult.fromJson(place.cast<String, dynamic>()) : null;
  }
}
