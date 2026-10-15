import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/billing.dart';

/// Wraps `/billing`: the landowner's plan, and paying for Pro through JazzCash.
class BillingRepository {
  final ApiService _api;
  BillingRepository([ApiService? api]) : _api = api ?? ApiService();

  Future<Billing> get() async =>
      Billing.fromJson((await _api.authGet(ApiConfig.billing))['data'] as Map<String, dynamic>);

  /// Pay for one prepaid period of Pro from a JazzCash mobile account. The
  /// server asks JazzCash, which asks the landowner for their MPIN on the
  /// phone; this waits for that (up to about a minute). Only the number and the
  /// CNIC digits are sent — the amount and the outcome are the server's.
  Future<BillingPaymentResult> pay({required String mobileNumber, required String cnicLast6}) async {
    final res = await _api.authPost(
      ApiConfig.billingPay,
      {'mobileNumber': mobileNumber, 'cnicLast6': cnicLast6},
      // The server waits up to 70 s for JazzCash; give it a little more.
      timeout: const Duration(seconds: 80),
    );
    return BillingPaymentResult.fromJson(res['data'] as Map<String, dynamic>);
  }

  /// The server asks JazzCash how a pending payment went — the app's word is
  /// never enough.
  Future<BillingPaymentResult> refresh() async {
    final res = await _api.authPost(ApiConfig.billingRefresh, const {});
    return BillingPaymentResult.fromJson(res['data'] as Map<String, dynamic>);
  }
}
