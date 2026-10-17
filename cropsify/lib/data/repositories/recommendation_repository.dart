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

  CropRecommendation _recommendation(Map<String, dynamic> res) {
    final data = res['data'] as Map<String, dynamic>;
    return CropRecommendation.fromJson(data['recommendation'] as Map<String, dynamic>);
  }
}
