import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/billing.dart';

/// Wraps `/billing`: the landowner's plan, and paying for Pro through Safepay.
class BillingRepository {
  final ApiService _api;
  BillingRepository([ApiService? api]) : _api = api ?? ApiService();

  Future<Billing> get() async =>
      Billing.fromJson((await _api.authGet(ApiConfig.billing))['data'] as Map<String, dynamic>);

  /// A Safepay checkout for one prepaid period of Pro. The server sets the
  /// amount and keeps the payment; the app only opens the link.
  Future<BillingCheckout> startCheckout() async {
    final res = await _api.authPost(ApiConfig.billingCheckout, const {});
    return BillingCheckout.fromJson(res['data'] as Map<String, dynamic>);
  }

  /// The server asks Safepay how a pending payment went — the app's word is
  /// never enough.
  Future<BillingPaymentResult> refresh() async {
    final res = await _api.authPost(ApiConfig.billingRefresh, const {});
    return BillingPaymentResult.fromJson(res['data'] as Map<String, dynamic>);
  }
}
