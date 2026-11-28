import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/price_model.dart';

/// Wraps `/prices`: the market price each crop is costed at, and the mandi
/// quotes behind it. Read-only — prices are set by an admin or the AMIS import.
class PriceRepository {
  final ApiService _api;
  PriceRepository([ApiService? api]) : _api = api ?? ApiService();

  Future<PriceBoard> board({String? province}) async {
    final url = province == null
        ? ApiConfig.prices
        : '${ApiConfig.prices}?province=${Uri.encodeQueryComponent(province)}';
    final res = await _api.authGet(url);
    return PriceBoard.fromJson(res['data'] as Map<String, dynamic>);
  }

  Future<PriceHistory> history(String cropId, {int days = 90}) async {
    final res = await _api.authGet('${ApiConfig.priceHistory(cropId)}?days=$days');
    return PriceHistory.fromJson(res['data'] as Map<String, dynamic>);
  }

  Future<MandiQuotes> markets(String cropId) async {
    final res = await _api.authGet(ApiConfig.priceMarkets(cropId));
    return MandiQuotes.fromJson(res['data'] as Map<String, dynamic>);
  }
}
