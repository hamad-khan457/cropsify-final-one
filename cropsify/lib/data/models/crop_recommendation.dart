/// One run of the crop recommendation pipeline for a parcel, as the backend
/// stored it (`/api/v1/recommendations`).
///
/// The agro service screens the parcel's agro-ecological zone for feasible
/// crops, estimates each one's yield with its trained model, costs it at the
/// current market price, and ranks by suitability blended with profit.
class CropRecommendation {
  final String id;
  final String parcelId;
  final DateTime? createdAt;
  final String? season;
  final String? district;
  final String? province;
  final String? acceptedCropId;
  final List<String> warnings;
  final List<RecommendedCrop> crops;

  const CropRecommendation({
    required this.id,
    required this.parcelId,
    this.createdAt,
    this.season,
    this.district,
    this.province,
    this.acceptedCropId,
    this.warnings = const [],
    this.crops = const [],
  });

  factory CropRecommendation.fromJson(Map<String, dynamic> j) {
    final resolution = j['resolution'] as Map<String, dynamic>?;
    final request = j['request'] as Map<String, dynamic>?;
    return CropRecommendation(
      id: '${j['id']}',
      parcelId: '${j['parcelId']}',
      createdAt: DateTime.tryParse('${j['createdAt']}'),
      season: request?['season'] as String?,
      district: resolution?['district'] as String?,
      province: resolution?['province'] as String?,
      acceptedCropId: j['acceptedCropId'] as String?,
      warnings: _strings(j['warnings']),
      crops: (j['recommendations'] as List? ?? const [])
          .map((e) => RecommendedCrop.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  /// "Okara, Punjab" — where the pipeline placed the parcel.
  String get place => [district, province].whereType<String>().join(', ');
}

/// A ranked crop. Yield and money fields are null when the pipeline could not
/// cost the crop; [missing] then says what the admin still has to add.
class RecommendedCrop {
  final int rank;
  final String cropId;
  final String cropName;
  final String? nameUr;
  final int matchPercent;
  final double suitabilityScore;
  final String rating;
  final List<String> reasons;
  final List<String> penalties;
  final List<String> missing;
  final double? kgPerAcre;
  final double? maundsPerAcre;
  final double? pricePer40kg;
  final double? inputCostPerAcre;
  final int? profitPerAcre;

  /// Whole-parcel totals, present when the parcel has an area.
  final int? parcelInputCost;
  final int? parcelProfit;
  final String? sowingLabel;
  final String? harvestLabel;

  const RecommendedCrop({
    required this.rank,
    required this.cropId,
    required this.cropName,
    this.nameUr,
    required this.matchPercent,
    required this.suitabilityScore,
    required this.rating,
    this.reasons = const [],
    this.penalties = const [],
    this.missing = const [],
    this.kgPerAcre,
    this.maundsPerAcre,
    this.pricePer40kg,
    this.inputCostPerAcre,
    this.profitPerAcre,
    this.parcelInputCost,
    this.parcelProfit,
    this.sowingLabel,
    this.harvestLabel,
  });

  factory RecommendedCrop.fromJson(Map<String, dynamic> j) {
    final suitability = j['suitability'] as Map<String, dynamic>? ?? const {};
    final estimate = j['yield_estimate'] as Map<String, dynamic>?;
    final economics = j['economics'] as Map<String, dynamic>?;
    final parcel = economics?['parcel'] as Map<String, dynamic>?;
    final calendar = j['calendar'] as Map<String, dynamic>?;
    return RecommendedCrop(
      rank: _i(j['rank']) ?? 0,
      cropId: '${j['crop_id']}',
      cropName: j['crop_name'] as String? ?? '${j['crop_id']}',
      nameUr: j['name_ur'] as String?,
      matchPercent: _i(j['match_percent']) ?? 0,
      suitabilityScore: _d(suitability['score']) ?? 0,
      rating: suitability['rating'] as String? ?? '',
      reasons: _strings(suitability['reasons']),
      penalties: _strings(suitability['penalties']),
      missing: _strings(j['missing']),
      kgPerAcre: _d(estimate?['kg_per_acre']),
      maundsPerAcre: _d(estimate?['maunds_per_acre']),
      pricePer40kg: _d(economics?['price_pkr_per_40kg']),
      inputCostPerAcre: _d(economics?['input_cost_pkr_per_acre']),
      profitPerAcre: _i(economics?['profit_pkr_per_acre']),
      parcelInputCost: _i(parcel?['input_cost_pkr']),
      parcelProfit: _i(parcel?['profit_pkr']),
      sowingLabel: (calendar?['sowing'] as Map<String, dynamic>?)?['label'] as String?,
      harvestLabel: (calendar?['harvest'] as Map<String, dynamic>?)?['label'] as String?,
    );
  }

  bool get isCosted => profitPerAcre != null;

  static const _numerals = ['I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII', 'IX', 'X'];

  /// The mock numbers its plans I, II, III.
  String get numeral => rank >= 1 && rank <= _numerals.length ? _numerals[rank - 1] : '$rank';
}

double? _d(dynamic v) => v == null ? null : double.tryParse(v.toString());
int? _i(dynamic v) => _d(v)?.round();
List<String> _strings(dynamic v) => (v as List? ?? const []).map((e) => '$e').toList();
