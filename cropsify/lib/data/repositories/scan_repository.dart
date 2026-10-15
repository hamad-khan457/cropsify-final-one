import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/scan_result_model.dart';

/// Wraps `/scan`.
///
/// There is no inference here and none on the server: the phone classifies the
/// leaf with the bundled TFLite model and this records the answer so it shows up
/// in history, on the parcel, and in the admin panel's disease counts.
///
/// `POST /scan/predict` answers with a **flat** body rather than the usual
/// `{success, message, data}` envelope — the endpoint predates the envelope and
/// the mobile client has always parsed it directly. `GET /scan/history` does use
/// the envelope, so the two are read differently on purpose.
class ScanRepository {
  final ApiService _api;
  ScanRepository([ApiService? api]) : _api = api ?? ApiService();

  /// Records a scan the device already computed and returns it with its server
  /// id. [parcelId] is optional; without one the scan is filed against the user
  /// alone and no parcel history picks it up.
  Future<ScanResultModel> record(ScanResultModel result, {String? parcelId}) async {
    final res = await _api.authPost(
      ApiConfig.scanPredict,
      result.toSubmitJson(parcelId: parcelId),
    );
    // Take only the id the server assigned. Everything else is kept from the
    // local result: the server echoes our own numbers back, and openTopCrop
    // exists nowhere but on this device.
    return result.withServerId(
      res['id'] == null ? null : '${res['id']}',
      parcelId: parcelId,
    );
  }

  /// Every scan this user has recorded, newest first.
  Future<List<ScanResultModel>> history() async {
    final res = await _api.authGet(ApiConfig.scanHistory);
    final data = res['data'] as Map<String, dynamic>;
    return (data['scans'] as List? ?? [])
        .map((s) => ScanResultModel.fromApi(s as Map<String, dynamic>))
        .toList();
  }
}
