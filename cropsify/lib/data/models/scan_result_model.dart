import 'scan_treatment_model.dart';

enum ScanStatus { healthy, warning, danger }

ScanStatus scanStatusFromString(String value) {
  switch (value) {
    case 'healthy': return ScanStatus.healthy;
    case 'danger':  return ScanStatus.danger;
    default:        return ScanStatus.warning;
  }
}

String scanStatusToString(ScanStatus status) => switch (status) {
      ScanStatus.healthy => 'healthy',
      ScanStatus.warning => 'warning',
      ScanStatus.danger  => 'danger',
    };

class ScanCandidate {
  final String disease;
  final String rawLabel;
  final double confidence;
  final ScanStatus status;

  const ScanCandidate({
    required this.disease,
    required this.rawLabel,
    required this.confidence,
    required this.status,
  });

  factory ScanCandidate.fromJson(Map<String, dynamic> j) => ScanCandidate(
        disease:    j['disease'] as String,
        rawLabel:   j['raw_label'] as String,
        confidence: (j['confidence'] as num).toDouble(),
        status:     scanStatusFromString(j['status'] as String? ?? 'warning'),
      );

  Map<String, dynamic> toJson() => {
        'disease':    disease,
        'raw_label':  rawLabel,
        'confidence': confidence,
        'status':     scanStatusToString(status),
      };
}

/// One disease scan — either just computed on this device, or read back from
/// `/scan/history`.
///
/// [toSubmitJson] is the exact shape `backend/src/modules/scan/scan.validators.js`
/// accepts. [openTopCrop] deliberately stays out of it: it describes how this
/// device reached the answer, not the answer, and the server has no column for it.
class ScanResultModel {
  /// Server id. Null until the scan has been recorded.
  final String? id;
  final String  disease;
  final String  rawLabel;
  final double  confidence;
  final ScanStatus status;
  final String? crop;
  final String? parcelId;
  final List<ScanCandidate> top5;
  final DateTime scanTime;

  /// Set when the crop was supplied but the unconstrained model favoured a
  /// *different* crop's disease. Crop conditioning renormalises inside the
  /// chosen crop, so a wrong crop yields a confident wrong answer with nothing
  /// on the face of it to show — this is that missing signal.
  final String? openTopCrop;

  /// What was applied against this scan, oldest first, with each one's ratings.
  /// Only read back from the server; a freshly computed scan has none.
  final List<ScanTreatment> treatments;

  /// Who filed it, on a parcel's history where it may be someone else.
  final String? scannedByName;

  /// What the disease response agent did with this scan when it was recorded
  /// (ER27): `treatment_task`, `already_open`, `noted` or null when it did
  /// nothing. Only on a freshly recorded scan — history does not carry it.
  final String? agentAction;

  /// The treatment task the agent raised (or the open one it found), so the
  /// screen offers no second "Create treatment task" for the same disease.
  final String? agentTaskId;

  /// The agent's own sentence about what it did, shown under the result.
  final String? agentMessage;

  const ScanResultModel({
    required this.disease,
    required this.rawLabel,
    required this.confidence,
    required this.status,
    required this.scanTime,
    this.id,
    this.crop,
    this.parcelId,
    this.top5 = const [],
    this.openTopCrop,
    this.treatments = const [],
    this.scannedByName,
    this.agentAction,
    this.agentTaskId,
    this.agentMessage,
  });

  bool get crossesCrop => openTopCrop != null;

  /// FR6.6 / ER26: below this the result is shown as uncertain, treatment is
  /// withheld and the farmer is pointed to a helpline instead. An admin sets it
  /// (system settings, scan_low_confidence_pct); AppState.loadClientSettings
  /// replaces this default after sign-in.
  static double lowConfidenceBelow = 60.0;

  bool get isLowConfidence => confidence < lowConfidenceBelow;

  factory ScanResultModel.fromApi(Map<String, dynamic> j) => ScanResultModel(
        id:         j['id'] == null ? null : '${j['id']}',
        disease:    j['disease'] as String,
        rawLabel:   j['raw_label'] as String,
        confidence: (j['confidence'] as num).toDouble(),
        status:     scanStatusFromString(j['status'] as String? ?? 'warning'),
        crop:       j['crop'] as String?,
        parcelId:   j['parcel_id'] == null ? null : '${j['parcel_id']}',
        top5: (j['top5'] as List? ?? [])
            .map((e) => ScanCandidate.fromJson(e as Map<String, dynamic>))
            .toList(),
        scanTime: j['created_at'] != null
            ? DateTime.parse(j['created_at'] as String).toLocal()
            : DateTime.now(),
        treatments: (j['treatments'] as List? ?? const [])
            .whereType<Map>()
            .map((t) => ScanTreatment.fromJson(t.cast<String, dynamic>()))
            .toList(),
        scannedByName: j['scanned_by_name'] as String?,
      );

  /// The locally computed result, plus what the server added when it was
  /// recorded. Everything else is kept from this object rather than re-read from
  /// the response: the server echoes the same numbers back, and [openTopCrop]
  /// only exists here.
  ScanResultModel withServerId(String? id, {String? parcelId, Map<String, dynamic>? agent}) =>
      ScanResultModel(
        id: id,
        disease: disease,
        rawLabel: rawLabel,
        confidence: confidence,
        status: status,
        crop: crop,
        parcelId: parcelId ?? this.parcelId,
        top5: top5,
        scanTime: scanTime,
        openTopCrop: openTopCrop,
        agentAction: agent?['action'] as String?,
        agentTaskId: agent?['task_id'] == null ? null : '${agent!['task_id']}',
        agentMessage: agent?['message'] as String?,
      );

  /// [taskId] is the task this scan was taken for — a satellite investigation
  /// asking "scan this zone" — so the server files the result on that task.
  Map<String, dynamic> toSubmitJson({String? parcelId, String? taskId}) => {
        'disease':    disease,
        'rawLabel':   rawLabel,
        'confidence': confidence,
        'status':     scanStatusToString(status),
        if (crop != null) 'crop': crop,
        if ((parcelId ?? this.parcelId) != null) 'parcelId': parcelId ?? this.parcelId,
        if (taskId != null) 'taskId': taskId,
        // Not openTopCrop itself (the server has no use for which crop), only
        // that the answer is suspect: the disease agent then raises nothing on
        // its own, because a crop-conditioned result can be confidently wrong.
        if (crossesCrop) 'cropMismatch': true,
        'top5': top5.map((c) => c.toJson()).toList(),
      };

  String get timeAgo {
    final diff = DateTime.now().difference(scanTime);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours   < 1) return '${diff.inMinutes} min ago';
    if (diff.inDays    < 1) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}
