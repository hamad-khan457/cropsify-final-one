import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/crop_recommendation.dart';

/// Wraps /recommendations. The backend allows the landowner role only (others
/// get a 403), and every call throws AppException on failure.
class RecommendationRepository {
  final ApiService _api;
  RecommendationRepository([ApiService? api]) : _api = api ?? ApiService();

  /// Runs the pipeline for one of the landowner's parcels. [season] defaults on
  /// the server to the next season to plant; [limit] (1–10) to 3.
  Future<CropRecommendation> recommend({
    required String parcelId,
    String? season,
    int? sowingMonth,
    double? availableWaterMm,
    int? limit,
  }) async {
    final res = await _api.authPost(ApiConfig.recommendations, {
      'parcelId': parcelId,
      if (season != null) 'season': season,
      if (sowingMonth != null) 'sowingMonth': sowingMonth,
      if (availableWaterMm != null) 'availableWaterMm': availableWaterMm,
      if (limit != null) 'limit': limit,
    });
    return _recommendation(res);
  }

  /// Records the chosen crop and makes it the parcel's active crop.
  Future<CropRecommendation> accept(String recommendationId, String cropId) async {
    final res = await _api.authPost(
      ApiConfig.recommendationAccept(recommendationId),
      {'cropId': cropId},
    );
    return _recommendation(res);
  }

  /// A stored recommendation exactly as it was made — never re-run, so a
  /// suggestion shows the figures it was made with.
  Future<CropRecommendation> get(String id) async =>
      _recommendation(await _api.authGet(ApiConfig.recommendation(id)));

  /// The parcel's open next-crop suggestion (FR2.14): made when a season ended
  /// and not yet accepted. Null when there is none.
  Future<({String id, List<String> crops})?> openSuggestion(String parcelId) async {
    final res = await _api.authGet('${ApiConfig.recommendations}?parcelId=$parcelId');
    final list = (res['data'] as Map<String, dynamic>)['recommendations'] as List? ?? const [];
    // Newest first, and only the newest counts: once the landowner has asked for
    // a recommendation of their own, or accepted one, the suggestion is answered.
    if (list.isEmpty) return null;
    final r = list.first as Map<String, dynamic>;
    if (r['trigger'] != 'season_end' || r['accepted_crop_id'] != null) return null;
    return (id: '${r['id']}', crops: (r['crops'] as List? ?? const []).map((c) => '$c').toList());
  }

  CropRecommendation _recommendation(Map<String, dynamic> res) {
    final data = res['data'] as Map<String, dynamic>;
    return CropRecommendation.fromJson(data['recommendation'] as Map<String, dynamic>);
  }
}
