import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/wage_model.dart';

/// Wraps `/wages`: the manager's wage requests, the landowner's approval and
/// payment, and the worker's own wage payments. The server works out every
/// amount from attendance and asks Safepay and the payout network how things
/// went — the app sends choices, opens links and asks again.
class WageRepository {
  final ApiService _api;
  WageRepository([ApiService? api]) : _api = api ?? ApiService();

  Map<String, dynamic> _data(Map<String, dynamic> res) => (res['data'] as Map).cast<String, dynamic>();

  static String _day(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// What each worker on [parcelId] earned between [from] and [to].
  Future<WagePreview> preview({required String parcelId, required DateTime from, required DateTime to}) async {
    final url = Uri.parse(ApiConfig.wagePreview)
        .replace(queryParameters: {'parcelId': parcelId, 'from': _day(from), 'to': _day(to)});
    return WagePreview.fromJson(_data(await _api.authGet(url.toString())));
  }

  Future<WageRequest> create({
    required String parcelId,
    required DateTime from,
    required DateTime to,
    required List<WageLineChoice> lines,
    String? note,
  }) async {
    final res = await _api.authPost(ApiConfig.wageRequests, {
      'parcelId': parcelId,
      'from': _day(from),
      'to': _day(to),
      'lines': lines.map((l) => l.toJson()).toList(),
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    });
    return _request(res);
  }

  WageRequest _request(Map<String, dynamic> res) =>
      WageRequest.fromJson((_data(res)['request'] as Map).cast<String, dynamic>());

  /// The caller's requests: as landowner, every one on their parcels; as
  /// manager, the ones they sent.
  Future<List<WageRequest>> list({String? parcelId}) async {
    final url = parcelId == null
        ? ApiConfig.wageRequests
        : Uri.parse(ApiConfig.wageRequests).replace(queryParameters: {'parcelId': parcelId}).toString();
    final items = _data(await _api.authGet(url))['items'];
    return items is List
        ? items.whereType<Map>().map((m) => WageRequest.fromJson(m.cast<String, dynamic>())).toList()
        : const [];
  }

  Future<WageRequest> get(String id) async => _request(await _api.authGet(ApiConfig.wageRequest(id)));

  /// "Approve & pay": a Safepay link for the Cropsify part, or none for cash only.
  Future<WageCheckout> approve(String id) async =>
      WageCheckout.fromJson(_data(await _api.authPost(ApiConfig.wageApprove(id), const {})));

  Future<WageRequest> reject(String id, String reason) async =>
      _request(await _api.authPost(ApiConfig.wageReject(id), {'reason': reason.trim()}));

  Future<WageRequest> withdraw(String id) async => _request(await _api.authPost(ApiConfig.wageWithdraw(id), const {}));

  /// Ask again: the server asks Safepay, then the payout network.
  Future<WageRequest> refresh(String id) async => _request(await _api.authPost(ApiConfig.wageRefresh(id), const {}));

  Future<WageRequest> cancelCheckout(String id) async =>
      _request(await _api.authPost(ApiConfig.wageCancelCheckout(id), const {}));

  WageLine _line(Map<String, dynamic> res) => WageLine.fromJson((_data(res)['line'] as Map).cast<String, dynamic>());

  /// The manager paid a cash line by hand.
  Future<WageLine> markCashPaid(String lineId) async => _line(await _api.authPost(ApiConfig.wageCashPaid(lineId), const {}));

  /// The worker's own wage payments and payout account.
  Future<MyWagePayments> mine() async => MyWagePayments.fromJson(_data(await _api.authGet(ApiConfig.wagesMine)));

  Future<WageLine> confirmReceived(String lineId) async =>
      _line(await _api.authPost(ApiConfig.wageReceived(lineId), const {}));

  Future<WageLine> reportNotReceived(String lineId, {String? note}) async => _line(await _api.authPost(
      ApiConfig.wageNotReceived(lineId), {if (note != null && note.trim().isNotEmpty) 'note': note.trim()}));

  /// What [workerId] (a workers.id) is owed now — the manager's Pay card.
  Future<WorkerOwed> owed(String workerId) async => WorkerOwed.fromJson(
      (_data(await _api.authGet(ApiConfig.workerOwed(workerId)))['owed'] as Map).cast<String, dynamic>());

  /// Pay [workerId] what is owed now: `cropsify` (a Safepay link to open) or
  /// `cash` (already handed over). [settle] is Pay & remove.
  Future<WorkerPayResult> payWorker(String workerId, {String method = 'cropsify', bool settle = false}) async =>
      WorkerPayResult.fromJson(
          _data(await _api.authPost(ApiConfig.workerPay(workerId), {'method': method, 'settle': settle})));
}
