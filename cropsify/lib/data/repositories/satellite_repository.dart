import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/satellite_model.dart';

/// Wraps `/satellite` — read-only.
///
/// There is deliberately no "refresh now": imagery is pulled by the backend's
/// scheduled agent (SRS CON-8), weekly per parcel, so a request here only ever
/// reads what that agent already measured and stored.
class SatelliteRepository {
  final ApiService _api;
  SatelliteRepository([ApiService? api]) : _api = api ?? ApiService();

  /// The latest usable pass, its stressed zones and the server's limitations.
  /// [pixels] false leaves out the per-pixel array when only the figures are needed.
  Future<SatelliteHealth> health(String parcelId, {bool pixels = true}) async {
    final res = await _api.authGet(
      pixels ? ApiConfig.satelliteHealth(parcelId) : '${ApiConfig.satelliteHealth(parcelId)}?pixels=false',
    );
    return SatelliteHealth.fromJson(res['data'] as Map<String, dynamic>);
  }

  /// Every pass, newest first — cloudy ones included and marked, so a gap in
  /// the trend is explained by the weather rather than left blank.
  Future<List<SatelliteScene>> history(String parcelId, {int limit = 26}) async {
    final res = await _api.authGet('${ApiConfig.satelliteHistory(parcelId)}?limit=$limit');
    final data = res['data'] as Map<String, dynamic>;
    return (data['scenes'] as List? ?? [])
        .whereType<Map>()
        .map((s) => SatelliteScene.fromJson(s.cast<String, dynamic>()))
        .toList();
  }

  Future<SatelliteZone> zone(String zoneId) async {
    final res = await _api.authGet(ApiConfig.satelliteZone(zoneId));
    final data = res['data'] as Map<String, dynamic>;
    return SatelliteZone.fromJson((data['zone'] as Map).cast<String, dynamic>());
  }
}
