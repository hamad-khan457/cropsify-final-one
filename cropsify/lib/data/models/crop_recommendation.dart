/// One run of the crop recommendation pipeline for a parcel, as the backend
/// stored it (`/api/v1/recommendations`).
///
/// The agro service screens the parcel's agro-ecological zone for feasible
/// crops, estimates each one's yield (the wheat model for wheat, otherwise the
/// 4-year district average of official yields), costs it at the current market
/// price, and ranks by suitability blended with profit.
///
/// The accept response adds the season it started: [planStatus] is 'active', or
/// 'awaiting_manager' when the parcel has nobody to run it ([needsManager]).
class CropRecommendation {
  final String id;
  final String parcelId;
  final DateTime? createdAt;
  final String? season;
  final String? district;
  final String? province;
  final String? acceptedCropId;

  /// 'landowner' (asked for), or 'season_end' — suggested unasked when the
  /// previous season on the parcel ended (FR2.14).
  final String trigger;

  /// How the parcel was placed: 'district name', or a nearest-centroid method
  /// when it was placed by its map position.
  final String? placedBy;

  /// Km from the parcel to the district it was placed in; set only when it was
  /// placed by its map position.
  final double? distanceKm;

  /// Districts nearer than [district] to some corner of the boundary.
  final List<String> otherDistricts;

  /// The pipeline's raw diagnostics. Written for the admin and developers - the
  /// app shows [notices] instead.
  final List<String> warnings;
  final List<RecommendedCrop> crops;

  /// Set on the accept response only.
  final String? planId;
  final String? planStatus;
  final bool needsManager;
  final int tasksCreated;
  final String? planConflict;

  const CropRecommendation({
    required this.id,
    required this.parcelId,
    this.createdAt,
    this.season,
    this.district,
    this.province,
    this.acceptedCropId,
    this.trigger = 'landowner',
    this.placedBy,
    this.distanceKm,
    this.otherDistricts = const [],
    this.warnings = const [],
    this.crops = const [],
    this.planId,
    this.planStatus,
    this.needsManager = false,
    this.tasksCreated = 0,
    this.planConflict,
  });

  factory CropRecommendation.fromJson(Map<String, dynamic> j) {
    final resolution = j['resolution'] as Map<String, dynamic>?;
    final request = j['request'] as Map<String, dynamic>?;
    final plan = j['plan'] as Map<String, dynamic>?;
    return CropRecommendation(
      id: '${j['id']}',
      parcelId: '${j['parcelId']}',
      createdAt: DateTime.tryParse('${j['createdAt']}'),
      season: request?['season'] as String?,
      district: resolution?['district'] as String?,
      province: resolution?['province'] as String?,
      acceptedCropId: j['acceptedCropId'] as String?,
      trigger: j['trigger'] as String? ?? 'landowner',
      placedBy: resolution?['method'] as String?,
      distanceKm: _d(resolution?['distance_km']),
      otherDistricts: _strings(resolution?['other_districts']),
      warnings: _strings(j['warnings']),
      crops: (j['recommendations'] as List? ?? const [])
          .map((e) => RecommendedCrop.fromJson(e as Map<String, dynamic>))
          .toList(),
      planId: plan?['id'] as String?,
      planStatus: j['planStatus'] as String? ?? plan?['status'] as String?,
      needsManager: j['needsManager'] == true,
      tasksCreated: _i(j['tasksCreated']) ?? 0,
      planConflict: j['planConflict'] as String?,
    );
  }

  /// The system's own next-crop suggestion, made when a season ended.
  bool get isSeasonEndSuggestion => trigger == 'season_end';

  /// "Okara, Punjab" — where the pipeline placed the parcel.
  String get place => [district, province].whereType<String>().join(', ');

  /// Beyond this a nearest-district match is a guess (the agro service's limit).
  static const _credibleKm = 120.0;

  /// What the landowner should know about where the plan was made for, in plain
  /// words. Cost, price and yield caveats are said on each crop instead.
  List<String> get notices {
    final placedByMap = placedBy != null && placedBy!.contains('centroid');
    final name = district ?? 'the nearest district';
    return [
      if (placedByMap && (distanceKm ?? 0) > _credibleKm)
        'This parcel is far from every district we have data for, so the plan is a rough '
            'guide only.'
      else if (placedByMap)
        'Planned for $name, the district nearest the parcel on the map. If that is wrong, '
            "add the district name to the parcel's location.",
      if (otherDistricts.isNotEmpty)
        'Part of this parcel lies nearer ${otherDistricts.join(', ')}; it was planned as $name.',
    ];
  }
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

  /// A bad and a good year, in 40 kg per acre. For wheat they are the model's
  /// tested P10/P90; for an average, the lowest and highest harvest it covers.
  final double? lowMaundsPerAcre;
  final double? highMaundsPerAcre;

  /// How the yield was worked out: wheat_model, district_avg_4yr,
  /// province_avg_4yr, national_avg_4yr or default_estimate.
  final String? yieldMethod;

  /// The wheat model's mode: 'trend_only' until Pakistani weather exists, when
  /// its weather ratio is not applied and the figure is the district trend.
  final String? wheatModelMode;
  final int? harvestYear;
  final double? pricePer40kg;
  final double? inputCostPerAcre;
  final int? profitPerAcre;

  /// Whole-parcel totals, present when the parcel has an area.
  final int? parcelInputCost;
  final int? parcelProfit;
  final double? parcelProduction40kg;
  /// Revenue before costs, for the whole parcel.
  final int? parcelRevenue;

  /// Revenue before costs, per acre.
  final int? revenuePerAcre;

  /// The input cost (and so the profit) is the starter data's indicative figure.
  final bool inputCostIsPlaceholder;

  /// How far to trust the market price: live, stale, manual or placeholder.
  final String? priceStatus;

  /// The parcel area the whole-parcel figures are for.
  final double? parcelAcres;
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
    this.lowMaundsPerAcre,
    this.highMaundsPerAcre,
    this.yieldMethod,
    this.wheatModelMode,
    this.harvestYear,
    this.pricePer40kg,
    this.inputCostPerAcre,
    this.profitPerAcre,
    this.parcelInputCost,
    this.parcelProfit,
    this.parcelProduction40kg,
    this.parcelRevenue,
    this.revenuePerAcre,
    this.inputCostIsPlaceholder = false,
    this.priceStatus,
    this.parcelAcres,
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
      lowMaundsPerAcre: _per40(estimate?['p10_kg_per_acre']),
      highMaundsPerAcre: _per40(estimate?['p90_kg_per_acre']),
      yieldMethod: estimate?['method'] as String?,
      wheatModelMode: (estimate?['wheat_model'] as Map<String, dynamic>?)?['mode'] as String?,
      harvestYear: _i(estimate?['harvest_year']),
      pricePer40kg: _d(economics?['price_pkr_per_40kg']),
      inputCostPerAcre: _d(economics?['input_cost_pkr_per_acre']),
      profitPerAcre: _i(economics?['profit_pkr_per_acre']),
      parcelInputCost: _i(parcel?['input_cost_pkr']),
      parcelProfit: _i(parcel?['profit_pkr']),
      parcelProduction40kg: _d(parcel?['production_40kg']),
      parcelRevenue: _i(parcel?['gross_revenue_pkr']),
      revenuePerAcre: _i(economics?['gross_revenue_pkr_per_acre']),
      inputCostIsPlaceholder: economics?['input_cost_is_placeholder'] == true,
      priceStatus: economics?['price_status'] as String?,
      parcelAcres: _d(parcel?['area_acres']),
      sowingLabel: (calendar?['sowing'] as Map<String, dynamic>?)?['label'] as String?,
      harvestLabel: (calendar?['harvest'] as Map<String, dynamic>?)?['label'] as String?,
    );
  }

  bool get isCosted => profitPerAcre != null;

  /// Said beside the price when it is not a recent market figure.
  String? get priceCaveat => switch (priceStatus) {
        'placeholder' => 'market price is a placeholder',
        'stale' => 'market price is out of date',
        _ => null,
      };

  /// "District trend" / "4-yr district average" — said beside the yield, so the
  /// figure can be questioned rather than taken on trust. Only a figure a model
  /// actually computed is called model output.
  String? get yieldMethodLabel => switch (yieldMethod) {
        'wheat_model' => wheatModelMode == 'trend_only' ? 'District trend' : 'Wheat model',
        'district_avg_4yr' => '4-yr district average',
        'province_avg_4yr' => '4-yr province average',
        'national_avg_4yr' => '4-yr national average',
        'default_estimate' => 'Default estimate (no official district data)',
        _ => null,
      };

  static const _numerals = ['I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII', 'IX', 'X'];

  /// The mock numbers its plans I, II, III.
  String get numeral => rank >= 1 && rank <= _numerals.length ? _numerals[rank - 1] : '$rank';
}

double? _d(dynamic v) => v == null ? null : double.tryParse(v.toString());
double? _per40(dynamic kg) => _d(kg) == null ? null : _d(kg)! / 40;
int? _i(dynamic v) => _d(v)?.round();
List<String> _strings(dynamic v) => (v as List? ?? const []).map((e) => '$e').toList();
