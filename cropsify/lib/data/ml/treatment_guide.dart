import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

const _treatmentAsset = 'assets/ml/treatments.json';

/// One numbered step of a treatment plan.
///
/// [points] carries the step's individual actions when there are several; [body]
/// is the prose when there is one. [warning] is shown under it in the caution
/// colour — it is only used for the pesticide safety line.
class TreatmentStep {
  final String title;
  final String? body;
  final List<String> points;
  final String? warning;

  const TreatmentStep({required this.title, this.body, this.points = const [], this.warning});
}

/// What to do about one model label, from the crop pest & disease control table
/// (`ml/knowledge/crop_pest_disease_control.csv`, built into
/// `assets/ml/treatments.json` by `ml/knowledge/build_treatments.py`).
class Treatment {
  final String recordId;
  final String sourceCrop;

  /// False when the table has no row for the scanned crop and the guidance is
  /// the general entry for this disease group, taken from another crop. The
  /// screen says so; the chemicals in it were not chosen for this crop.
  final bool cropSpecific;
  final String standardName;
  final String causalAgent;
  final String symptoms;
  final String threshold;
  final List<String> cultural;
  final String? biological;
  final String? chemical;

  /// True when [chemical] names a pesticide, so the registration and PHI
  /// warning belongs under it. A disorder whose chemical step is "No chemical
  /// control" has nothing to warn about.
  final bool chemicalSafety;
  final String? dataNote;
  final String? mappingNote;
  final List<String> sources;
  final String safetyNote;

  // ── Diagnosis (FE-2) ──
  final String? affectedParts;
  final String? spread;
  final String? favourableConditions;

  // ── Application and safety (FE-3, FE-4) ──
  final String? applicationMethod;
  final String? timing;

  /// Protective equipment; only set where the chemical step names a pesticide.
  final String? ppe;

  /// Label figures. Present only when the table names [doseSourceUrl] — the
  /// build drops any figure without a source, so null means "follow the label",
  /// never "none needed".
  ///
  /// [dose] is quoted as the source prints it; [doseUnit] says what it is per
  /// (one of [doseUnits]). A dose without a known unit is dropped too: a farmer
  /// who reads "2.5 g per litre" as per acre under-doses by a factor of ~100.
  final String? dose;
  final String? doseUnit;
  final int? reentryHours;
  final int? phiDays;
  final String? doseSourceUrl;

  /// Resistant varieties, sanitation and monitoring, one action each (FE-6).
  final List<String> prevention;

  const Treatment({
    required this.recordId,
    required this.sourceCrop,
    required this.cropSpecific,
    required this.standardName,
    required this.causalAgent,
    required this.symptoms,
    required this.threshold,
    required this.cultural,
    required this.biological,
    required this.chemical,
    required this.chemicalSafety,
    required this.dataNote,
    required this.mappingNote,
    required this.sources,
    required this.safetyNote,
    this.affectedParts,
    this.spread,
    this.favourableConditions,
    this.applicationMethod,
    this.timing,
    this.ppe,
    this.dose,
    this.doseUnit,
    this.reentryHours,
    this.phiDays,
    this.doseSourceUrl,
    this.prevention = const [],
  });

  /// What a dose can be measured against, as written under it. Same codes as
  /// `DOSE_UNITS` in `ml/knowledge/build_treatments.py`. Null: nothing to add.
  static const doseUnits = <String, String?>{
    'acre': null,
    'litre_spray': 'This is per litre of spray water, not per acre.',
    'litre_dip': 'This is per litre of dip solution, not per acre.',
    'kg_seed': 'This is per kg of seed, not per acre.',
  };

  factory Treatment.fromJson(Map<String, dynamic> j, String safetyNote) {
    // Belt and braces: the build already drops unsourced figures, and the
    // app refuses one too rather than trust a hand-edited asset.
    final sourced = j['dose_source_url'] != null;
    final unit = j['dose_unit'] as String?;
    final doseKnown = sourced && doseUnits.containsKey(unit);
    return Treatment(
        recordId: j['record_id'] as String,
        sourceCrop: j['source_crop'] as String,
        cropSpecific: j['crop_specific'] as bool? ?? false,
        standardName: j['standard_name'] as String,
        causalAgent: j['causal_agent'] as String? ?? '',
        symptoms: j['symptoms'] as String? ?? '',
        threshold: j['threshold'] as String? ?? '',
        cultural: (j['cultural'] as List? ?? const []).cast<String>(),
        biological: j['biological'] as String?,
        chemical: j['chemical'] as String?,
        chemicalSafety: j['chemical_safety'] as bool? ?? true,
        dataNote: j['data_note'] as String?,
        mappingNote: j['mapping_note'] as String?,
        sources: (j['sources'] as List? ?? const []).cast<String>(),
        safetyNote: safetyNote,
        affectedParts: j['affected_parts'] as String?,
        spread: j['spread'] as String?,
        favourableConditions: j['favourable_conditions'] as String?,
        applicationMethod: j['application_method'] as String?,
        timing: j['timing'] as String?,
        ppe: j['ppe'] as String?,
        dose: doseKnown ? j['dose'] as String? : null,
        doseUnit: doseKnown ? unit : null,
        reentryHours: sourced ? (j['reentry_hours'] as num?)?.toInt() : null,
        phiDays: sourced ? (j['phi_days'] as num?)?.toInt() : null,
        doseSourceUrl: j['dose_source_url'] as String?,
        prevention: (j['prevention'] as List? ?? const []).cast<String>(),
      );
  }

  bool get hasDiagnosis =>
      affectedParts != null || spread != null || favourableConditions != null;

  /// A safety card belongs wherever a pesticide is named.
  bool get hasSafety => chemical != null && chemicalSafety;

  /// The dose line under the chemical step: the sourced figure, or an honest
  /// "follow the label" — never an invented number.
  String get doseLine {
    if (dose == null) {
      return 'Dose: follow the product label. Cropsify has no sourced figure for this entry.';
    }
    final host = Uri.tryParse(doseSourceUrl!)?.host.replaceFirst('www.', '') ?? doseSourceUrl;
    final basis = doseUnits[doseUnit];
    return 'Dose: $dose ($host).${basis == null ? '' : ' $basis'}';
  }

  /// The plan in the order a farmer should work through it: confirm the
  /// diagnosis, decide whether it is worth acting on, then the cheapest and
  /// safest measures first, chemicals last, and a re-scan to check.
  List<TreatmentStep> get steps {
    final out = <TreatmentStep>[
      TreatmentStep(
        title: 'Confirm the symptoms',
        body: causalAgent.isEmpty || causalAgent == '—'
            ? symptoms
            : '$symptoms Cause: $causalAgent.',
      ),
    ];
    // "Not applicable — assess new growth first" still carries advice; plain
    // "Not applicable" does not, and gets no step.
    final when = threshold.startsWith('Not applicable')
        ? threshold.substring('Not applicable'.length).replaceFirst(RegExp(r'^\s*[—–-]\s*'), '').trim()
        : threshold;
    if (when.isNotEmpty) {
      out.add(TreatmentStep(
        title: 'Decide when to act',
        body: when == threshold
            ? 'Action threshold: $threshold.'
            : '${when[0].toUpperCase()}${when.substring(1)}.',
      ));
    }
    if (cultural.isNotEmpty) {
      out.add(TreatmentStep(title: 'Field practices — start here', points: cultural));
    }
    if (biological != null) {
      out.add(TreatmentStep(title: 'Biological control', body: biological));
    }
    if (chemical != null) {
      out.add(TreatmentStep(
        title: 'Chemical control — only if needed',
        body: chemical,
        points: [
          if (chemicalSafety) doseLine,
          if (applicationMethod != null) 'How: $applicationMethod.',
          if (timing != null) 'When: $timing.',
        ],
        warning: chemicalSafety ? safetyNote : null,
      ));
    }
    out.add(const TreatmentStep(
      title: 'Check the result',
      body: 'Scan the same plants again after treatment. If the disease keeps '
          'spreading, contact your local agriculture extension office.',
    ));
    return out;
  }

  /// Source sites by host name, for a one-line attribution.
  List<String> get sourceHosts => {
        for (final s in sources) Uri.tryParse(s)?.host.replaceFirst('www.', '') ?? s,
      }.where((h) => h.isNotEmpty).toList();
}

/// Looks up treatment guidance for a model label. Bundled and offline, like the
/// model itself: a farmer who just diagnosed a leaf in the field may have no
/// signal to fetch advice with.
class TreatmentGuide {
  static final TreatmentGuide _instance = TreatmentGuide._();
  TreatmentGuide._();
  factory TreatmentGuide() => _instance;

  Map<String, Treatment>? _byLabel;
  Future<void>? _loading;

  Future<void> _ensureLoaded() {
    if (_byLabel != null) return Future.value();
    return _loading ??= _load()..whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    final json = jsonDecode(await rootBundle.loadString(_treatmentAsset)) as Map<String, dynamic>;
    final safety = json['safety_note'] as String? ?? '';
    final raw = json['treatments'] as Map<String, dynamic>;
    _byLabel = raw.map(
      (label, t) => MapEntry(label, Treatment.fromJson(t as Map<String, dynamic>, safety)),
    );
  }

  /// Guidance for [rawLabel] (e.g. `rice__blast`), or null when the table has
  /// no entry that fits — the screen then says so instead of guessing.
  Future<Treatment?> forLabel(String rawLabel) async {
    await _ensureLoaded();
    return _byLabel![rawLabel];
  }
}
