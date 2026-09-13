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

class ScanResultModel {
  final String  disease;
  final String  rawLabel;
  final double  confidence;
  final ScanStatus status;
  final String? crop;
  final List<ScanCandidate> top5;
  final DateTime scanTime;

  const ScanResultModel({
    required this.disease,
    required this.rawLabel,
    required this.confidence,
    required this.status,
    this.crop,
    this.top5 = const [],
    required this.scanTime,
  });

  factory ScanResultModel.fromApi(Map<String, dynamic> j) => ScanResultModel(
        disease:    j['disease'] as String,
        rawLabel:   j['raw_label'] as String,
        confidence: (j['confidence'] as num).toDouble(),
        status:     scanStatusFromString(j['status'] as String? ?? 'warning'),
        crop:       j['crop'] as String?,
        top5: (j['top5'] as List? ?? [])
            .map((e) => ScanCandidate.fromJson(e as Map<String, dynamic>))
            .toList(),
        scanTime: j['created_at'] != null
            ? DateTime.parse(j['created_at'] as String).toLocal()
            : DateTime.now(),
      );

  Map<String, dynamic> toSubmitJson({String? parcelId}) => {
        'disease':    disease,
        'rawLabel':   rawLabel,
        'confidence': confidence,
        'status':     scanStatusToString(status),
        if (crop != null) 'crop': crop,
        if (parcelId != null) 'parcelId': parcelId,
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
