/// What was done about a scan and whether it worked (`/scan/:id/treatments`,
/// `/scan/treatments/:id/follow-up`), and what the server derived from a parcel's
/// scan history (`/scan/insights`, `/scan/prevention`).
///
/// All of it is server-derived: the parcel of a treatment comes from its scan,
/// the times from the server clock, seasons and recurrence from stored scans.
/// The app only displays these.
library;

DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();

/// How a treatment was applied. Matches the backend's `method` CHECK.
enum TreatmentMethod { cultural, biological, chemical }

TreatmentMethod treatmentMethodFrom(String? v) => switch (v) {
      'biological' => TreatmentMethod.biological,
      'chemical' => TreatmentMethod.chemical,
      _ => TreatmentMethod.cultural,
    };

extension TreatmentMethodLabel on TreatmentMethod {
  String get label => switch (this) {
        TreatmentMethod.cultural => 'Field practice',
        TreatmentMethod.biological => 'Biological',
        TreatmentMethod.chemical => 'Chemical spray',
      };
}

/// One effectiveness rating of a treatment, 1 (no effect) to 5 (cleared up).
class ScanFollowUp {
  final String id;
  final String treatmentId;
  final String? followUpScanId;
  final int effectiveness;
  final String? photoId;
  final String? notes;
  final String? ratedByName;
  final DateTime? ratedAt;

  const ScanFollowUp({
    required this.id,
    required this.treatmentId,
    required this.effectiveness,
    this.followUpScanId,
    this.photoId,
    this.notes,
    this.ratedByName,
    this.ratedAt,
  });

  factory ScanFollowUp.fromJson(Map<String, dynamic> j) => ScanFollowUp(
        id: '${j['id']}',
        treatmentId: '${j['treatment_id']}',
        followUpScanId: j['follow_up_scan_id'] as String?,
        effectiveness: (j['effectiveness'] as num?)?.toInt() ?? 0,
        photoId: j['photo_id'] as String?,
        notes: j['notes'] as String?,
        ratedByName: j['rated_by_name'] as String?,
        ratedAt: _date(j['rated_at']),
      );

  static const labels = {
    1: 'No effect',
    2: 'Slightly better',
    3: 'Partly controlled',
    4: 'Mostly controlled',
    5: 'Cleared up',
  };

  String get effectivenessLabel => labels[effectiveness] ?? '$effectiveness/5';
}

/// What was applied against one scan. Append-only on the server.
class ScanTreatment {
  final String id;
  final String scanId;
  final String parcelId;
  final TreatmentMethod method;
  final String? product;
  final String? doseText;
  final String? notes;
  final String? taskId;
  final String? rescanTaskId;
  final String? appliedByName;
  final DateTime? appliedAt;

  /// Oldest first, as the server orders them.
  final List<ScanFollowUp> followUps;

  const ScanTreatment({
    required this.id,
    required this.scanId,
    required this.parcelId,
    required this.method,
    this.product,
    this.doseText,
    this.notes,
    this.taskId,
    this.rescanTaskId,
    this.appliedByName,
    this.appliedAt,
    this.followUps = const [],
  });

  factory ScanTreatment.fromJson(Map<String, dynamic> j) => ScanTreatment(
        id: '${j['id']}',
        scanId: '${j['scan_id']}',
        parcelId: '${j['parcel_id']}',
        method: treatmentMethodFrom(j['method'] as String?),
        product: j['product'] as String?,
        doseText: j['dose_text'] as String?,
        notes: j['notes'] as String?,
        taskId: j['task_id'] as String?,
        rescanTaskId: j['rescan_task_id'] as String?,
        appliedByName: j['applied_by_name'] as String?,
        appliedAt: _date(j['applied_at']),
        followUps: (j['followups'] as List? ?? const [])
            .whereType<Map>()
            .map((f) => ScanFollowUp.fromJson(f.cast<String, dynamic>()))
            .toList(),
      );

  /// "Propiconazole 25 EC — 200 ml", or the method when nothing more was said.
  String get summary {
    final what = (product?.trim().isNotEmpty ?? false) ? product!.trim() : method.label;
    final dose = doseText?.trim();
    return dose == null || dose.isEmpty ? what : '$what — $dose';
  }

  ScanFollowUp? get latestFollowUp => followUps.isEmpty ? null : followUps.last;
}

/// "Rust seen in 3 of the last 4 Rabi seasons scanned on Parcel B".
class ScanInsight {
  final String parcelId;
  final String parcelName;
  final String rawLabel;
  final String disease;
  final String seasonType;
  final int seenIn;
  final int ofLast;
  final List<String> seasons;
  final bool recurring;
  final String summary;
  final DateTime? lastSeenAt;

  const ScanInsight({
    required this.parcelId,
    required this.parcelName,
    required this.rawLabel,
    required this.disease,
    required this.seasonType,
    required this.seenIn,
    required this.ofLast,
    required this.seasons,
    required this.recurring,
    required this.summary,
    this.lastSeenAt,
  });

  factory ScanInsight.fromJson(Map<String, dynamic> j) => ScanInsight(
        parcelId: '${j['parcel_id']}',
        parcelName: j['parcel_name'] as String? ?? '',
        rawLabel: j['raw_label'] as String? ?? '',
        disease: j['disease'] as String? ?? '',
        seasonType: j['season_type'] as String? ?? '',
        seenIn: (j['seen_in'] as num?)?.toInt() ?? 0,
        ofLast: (j['of_last'] as num?)?.toInt() ?? 0,
        seasons: (j['seasons'] as List? ?? const []).cast<String>(),
        recurring: j['recurring'] as bool? ?? false,
        summary: j['summary'] as String? ?? '',
        lastSeenAt: _date(j['last_seen_at']),
      );
}

/// One piece of prevention advice and the history fact that put it there.
class PreventionItem {
  final String parcelId;
  final String parcelName;
  final String rawLabel;
  final String disease;

  /// `prevention` (from the disease table) or `rotation` (from the rotation rules).
  final String kind;
  final String text;
  final String basis;
  final String? source;
  final bool recurring;

  const PreventionItem({
    required this.parcelId,
    required this.parcelName,
    required this.rawLabel,
    required this.disease,
    required this.kind,
    required this.text,
    required this.basis,
    required this.recurring,
    this.source,
  });

  factory PreventionItem.fromJson(Map<String, dynamic> j) => PreventionItem(
        parcelId: '${j['parcel_id']}',
        parcelName: j['parcel_name'] as String? ?? '',
        rawLabel: j['raw_label'] as String? ?? '',
        disease: j['disease'] as String? ?? '',
        kind: j['kind'] as String? ?? 'prevention',
        text: j['text'] as String? ?? '',
        basis: j['basis'] as String? ?? '',
        recurring: j['recurring'] as bool? ?? false,
        source: j['source'] as String?,
      );

  bool get isRotation => kind == 'rotation';
}

/// The whole `/scan/prevention` answer. [limitations] are said out loud, never
/// dropped: "rotation advice is missing" is different from "no rotation advice".
class PreventionAdvice {
  final List<PreventionItem> items;
  final List<String> limitations;

  const PreventionAdvice({this.items = const [], this.limitations = const []});

  factory PreventionAdvice.fromJson(Map<String, dynamic> j) => PreventionAdvice(
        items: (j['items'] as List? ?? const [])
            .whereType<Map>()
            .map((i) => PreventionItem.fromJson(i.cast<String, dynamic>()))
            .toList(),
        limitations: (j['limitations'] as List? ?? const []).cast<String>(),
      );

  bool get isEmpty => items.isEmpty && limitations.isEmpty;

  /// Items grouped by disease, in the server's order.
  Map<String, List<PreventionItem>> get byDisease {
    final out = <String, List<PreventionItem>>{};
    for (final i in items) {
      (out['${i.parcelId}|${i.rawLabel}'] ??= []).add(i);
    }
    return out;
  }
}
