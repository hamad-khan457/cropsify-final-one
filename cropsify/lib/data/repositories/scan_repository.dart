import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/scan_result_model.dart';
import '../models/scan_treatment_model.dart';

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
  Future<ScanResultModel> record(ScanResultModel result, {String? parcelId, String? taskId}) async {
    final res = await _api.authPost(
      ApiConfig.scanPredict,
      result.toSubmitJson(parcelId: parcelId, taskId: taskId),
    );
    // Take only the id the server assigned, and what the disease agent did.
    // Everything else is kept from the local result: the server echoes our own
    // numbers back, and openTopCrop exists nowhere but on this device.
    final agent = res['agent'];
    return result.withServerId(
      res['id'] == null ? null : '${res['id']}',
      parcelId: parcelId,
      agent: agent is Map ? agent.cast<String, dynamic>() : null,
    );
  }

  /// Every scan this user has recorded, newest first — or, with [parcelId],
  /// every scan anyone filed on that parcel. Each carries its treatment chain.
  Future<List<ScanResultModel>> history({String? parcelId}) async {
    final url = parcelId == null
        ? ApiConfig.scanHistory
        : '${ApiConfig.scanHistory}?parcelId=${Uri.encodeQueryComponent(parcelId)}';
    final res = await _api.authGet(url);
    final data = res['data'] as Map<String, dynamic>;
    return (data['scans'] as List? ?? [])
        .map((s) => ScanResultModel.fromApi(s as Map<String, dynamic>))
        .toList();
  }

  /// One scan with its treatment chain.
  Future<ScanResultModel> scan(String id) async {
    final res = await _api.authGet(ApiConfig.scanById(id));
    return ScanResultModel.fromApi(
        (res['data'] as Map<String, dynamic>)['scan'] as Map<String, dynamic>);
  }

  /// Records what was applied. The server takes the parcel from the scan and the
  /// time from its own clock.
  Future<ScanTreatment> recordTreatment(
    String scanId, {
    required TreatmentMethod method,
    String? product,
    String? doseText,
    String? notes,
    String? taskId,
  }) async {
    final res = await _api.authPost(ApiConfig.scanTreatments(scanId), {
      'method': method.name,
      if (product != null && product.trim().isNotEmpty) 'product': product.trim(),
      if (doseText != null && doseText.trim().isNotEmpty) 'doseText': doseText.trim(),
      if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      if (taskId != null) 'taskId': taskId,
    });
    return ScanTreatment.fromJson(
        (res['data'] as Map<String, dynamic>)['treatment'] as Map<String, dynamic>);
  }

  /// Rates a treatment 1–5, optionally against a new scan and an opt-in photo.
  Future<void> addFollowUp(
    String treatmentId, {
    required int effectiveness,
    String? followUpScanId,
    String? photoId,
    String? notes,
  }) async {
    await _api.authPost(ApiConfig.scanFollowUp(treatmentId), {
      'effectiveness': effectiveness,
      if (followUpScanId != null) 'followUpScanId': followUpScanId,
      if (photoId != null) 'photoId': photoId,
      if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
    });
  }

  /// Uploads a before/after photo. Only ever called on the user's explicit
  /// choice: every scan photo otherwise stays on the phone.
  Future<String> uploadTreatmentPhoto(String path) async {
    final res = await _api.authPostFile(
      ApiConfig.attachments,
      path,
      fieldName: 'file',
      fields: {'kind': 'treatment_photo'},
    );
    return ((res['data'] as Map<String, dynamic>)['attachment'] as Map<String, dynamic>)['id']
        .toString();
  }

  Future<List<ScanInsight>> insights({String? parcelId}) async {
    final url = parcelId == null
        ? ApiConfig.scanInsights
        : '${ApiConfig.scanInsights}?parcelId=${Uri.encodeQueryComponent(parcelId)}';
    final res = await _api.authGet(url);
    return ((res['data'] as Map<String, dynamic>)['insights'] as List? ?? const [])
        .whereType<Map>()
        .map((i) => ScanInsight.fromJson(i.cast<String, dynamic>()))
        .toList();
  }

  Future<PreventionAdvice> prevention({String? parcelId}) async {
    final url = parcelId == null
        ? ApiConfig.scanPrevention
        : '${ApiConfig.scanPrevention}?parcelId=${Uri.encodeQueryComponent(parcelId)}';
    final res = await _api.authGet(url);
    return PreventionAdvice.fromJson(res['data'] as Map<String, dynamic>);
  }
}
