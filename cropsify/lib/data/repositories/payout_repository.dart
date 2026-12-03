import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/payout_model.dart';
import '../models/wage_model.dart';

/// Wraps `/payouts`: paying a manager through Cropsify, and the manager's
/// payout account. The server sets every amount and asks Safepay and the payout
/// network how things went — the app only opens links and asks again.
class PayoutRepository {
  final ApiService _api;
  PayoutRepository([ApiService? api]) : _api = api ?? ApiService();

  Map<String, dynamic> _data(Map<String, dynamic> res) => (res['data'] as Map).cast<String, dynamic>();

  /// The manager's own payout account (null until they add one).
  Future<PayoutAccount?> account() async => PayoutAccount.maybe(_data(await _api.authGet(ApiConfig.payoutAccount))['account']);

  /// Save or change it. A change needs the [password].
  Future<PayoutAccount?> saveAccount({
    required String method,
    required String accountTitle,
    required String accountNumber,
    String? bankName,
    String? password,
  }) async {
    final res = await _api.authPut(ApiConfig.payoutAccount, {
      'method': method,
      'accountTitle': accountTitle.trim(),
      'accountNumber': accountNumber.trim(),
      if (bankName != null && bankName.trim().isNotEmpty) 'bankName': bankName.trim(),
      if (password != null && password.isNotEmpty) 'password': password,
    });
    return PayoutAccount.maybe(_data(res)['account']);
  }

  /// A worker's account: saved only once the code texted to their own phone
  /// is typed in ([verifyAccount]). Returns the pending code request.
  Future<PendingPayoutCode> startWorkerAccount({
    required String method,
    required String accountTitle,
    required String accountNumber,
  }) async {
    final data = _data(await _api.authPut(ApiConfig.payoutAccount, {
      'method': method,
      'accountTitle': accountTitle.trim(),
      'accountNumber': accountNumber.trim(),
    }));
    return PendingPayoutCode.maybe(data['pending'], sandboxCode: data['sandboxCode'] as String?)!;
  }

  Future<PayoutAccount?> verifyAccount({required String requestId, required String code}) async =>
      PayoutAccount.maybe(_data(await _api.authPost(ApiConfig.payoutAccountVerify, {
        'requestId': requestId,
        'code': code.trim(),
      }))['account']);

  /// A Safepay checkout for everything owed on an assignment. [settle] also
  /// removes the manager once the payment is confirmed.
  Future<TransferCheckout> checkout(String assignmentId, {bool settle = false}) async {
    final res = await _api.authPost(ApiConfig.payoutCheckout(assignmentId), {'kind': settle ? 'settlement' : 'payment'});
    return TransferCheckout.fromJson(_data(res));
  }

  Future<ManagerTransfer> _transfer(Future<Map<String, dynamic>> call) async =>
      ManagerTransfer.fromJson((_data(await call)['transfer'] as Map).cast<String, dynamic>());

  /// Ask again: the server asks Safepay, then the payout network.
  Future<ManagerTransfer> refresh(String id) => _transfer(_api.authPost(ApiConfig.payoutTransferRefresh(id), const {}));

  Future<ManagerTransfer> cancel(String id) => _transfer(_api.authPost(ApiConfig.payoutTransferCancel(id), const {}));

  Future<ManagerTransfer> confirmReceived(String id) =>
      _transfer(_api.authPost(ApiConfig.payoutTransferReceived(id), const {}));

  Future<ManagerTransfer> reportNotReceived(String id, {String? note}) => _transfer(_api.authPost(
      ApiConfig.payoutTransferNotReceived(id), {if (note != null && note.trim().isNotEmpty) 'note': note.trim()}));
}
