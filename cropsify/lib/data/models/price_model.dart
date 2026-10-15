/// Market prices as the crop recommender costs them (`GET /prices`), and the
/// Punjab mandi quotes behind them (`/prices/:crop/markets`, `/history`).
///
/// Every figure is the server's. The app never derives a price: the status and
/// age say how far to trust one, and the screen shows them beside the number.
library;

double? _d(dynamic v) => v == null ? null : (v is num ? v.toDouble() : double.tryParse('$v'));
int _i(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse('$v');

/// live: from AMIS within a week · stale: from AMIS, older · manual: an admin's
/// figure · placeholder: the unverified seed value · missing: none at all.
enum PriceStatus { live, stale, manual, placeholder, missing }

PriceStatus _status(dynamic v) => PriceStatus.values
    .firstWhere((s) => s.name == v, orElse: () => PriceStatus.missing);

class MarketSummary {
  final DateTime? priceDate;
  final int quotes;
  final int markets;
  final double median;
  final double low;
  final double high;

  const MarketSummary({
    required this.priceDate,
    required this.quotes,
    required this.markets,
    required this.median,
    required this.low,
    required this.high,
  });

  factory MarketSummary.fromJson(Map<String, dynamic> j) => MarketSummary(
        priceDate: _date(j['price_date']),
        quotes: _i(j['quotes']),
        markets: _i(j['markets']),
        median: _d(j['median_pkr_per_40kg']) ?? 0,
        low: _d(j['low_pkr_per_40kg']) ?? 0,
        high: _d(j['high_pkr_per_40kg']) ?? 0,
      );
}

class CropPrice {
  final String cropId;
  final String cropName;
  final String? nameUr;
  final PriceStatus status;
  final double? pricePer40kg;
  final double? inputCostPerAcre;
  final DateTime? effectiveFrom;
  final int? ageDays;
  final String? province;
  final String? source;
  final String? notes;
  final MarketSummary? latestMarket;

  /// Why AMIS cannot price this crop, when it cannot (sugarcane, berseem, soybean).
  final String? amisCoverage;

  const CropPrice({
    required this.cropId,
    required this.cropName,
    required this.status,
    this.nameUr,
    this.pricePer40kg,
    this.inputCostPerAcre,
    this.effectiveFrom,
    this.ageDays,
    this.province,
    this.source,
    this.notes,
    this.latestMarket,
    this.amisCoverage,
  });

  factory CropPrice.fromJson(Map<String, dynamic> j) => CropPrice(
        cropId: '${j['crop_id']}',
        cropName: '${j['crop_name'] ?? j['crop_id']}',
        nameUr: j['name_ur'] as String?,
        status: _status(j['status']),
        pricePer40kg: _d(j['price_pkr_per_40kg']),
        inputCostPerAcre: _d(j['input_cost_pkr_per_acre']),
        effectiveFrom: _date(j['effective_from']),
        ageDays: j['age_days'] == null ? null : _i(j['age_days']),
        province: j['province'] as String?,
        source: j['source'] as String?,
        notes: j['notes'] as String?,
        latestMarket: j['latest_market'] is Map
            ? MarketSummary.fromJson((j['latest_market'] as Map).cast<String, dynamic>())
            : null,
        amisCoverage: j['amis_coverage'] as String?,
      );
}

class PriceBoard {
  final String? province;
  final DateTime? asOf;
  final List<CropPrice> prices;

  const PriceBoard({required this.province, required this.asOf, required this.prices});

  factory PriceBoard.fromJson(Map<String, dynamic> j) => PriceBoard(
        province: j['province'] as String?,
        asOf: _date(j['as_of']),
        prices: (j['prices'] as List? ?? const [])
            .map((p) => CropPrice.fromJson((p as Map).cast<String, dynamic>()))
            .toList(),
      );
}

class DailyMarketPrice {
  final DateTime date;
  final int quotes;
  final double median;
  final double low;
  final double high;

  const DailyMarketPrice({
    required this.date,
    required this.quotes,
    required this.median,
    required this.low,
    required this.high,
  });

  factory DailyMarketPrice.fromJson(Map<String, dynamic> j) => DailyMarketPrice(
        date: _date(j['price_date']) ?? DateTime.fromMillisecondsSinceEpoch(0),
        quotes: _i(j['quotes']),
        median: _d(j['median_pkr_per_40kg']) ?? 0,
        low: _d(j['low_pkr_per_40kg']) ?? 0,
        high: _d(j['high_pkr_per_40kg']) ?? 0,
      );
}

class PriceHistory {
  final String cropId;
  final List<DailyMarketPrice> daily;

  const PriceHistory({required this.cropId, required this.daily});

  factory PriceHistory.fromJson(Map<String, dynamic> j) => PriceHistory(
        cropId: '${j['crop_id']}',
        daily: (j['daily'] as List? ?? const [])
            .map((d) => DailyMarketPrice.fromJson((d as Map).cast<String, dynamic>()))
            .toList(),
      );
}

class MandiQuote {
  final String marketName;
  final String commodityName;
  final double? min;
  final double? max;
  final double fqp;

  const MandiQuote({
    required this.marketName,
    required this.commodityName,
    required this.fqp,
    this.min,
    this.max,
  });

  factory MandiQuote.fromJson(Map<String, dynamic> j) => MandiQuote(
        marketName: '${j['market_name']}',
        commodityName: '${j['commodity_name']}',
        min: _d(j['min_pkr_per_40kg']),
        max: _d(j['max_pkr_per_40kg']),
        fqp: _d(j['fqp_pkr_per_40kg']) ?? 0,
      );
}

class MandiQuotes {
  final DateTime? priceDate;
  final List<MandiQuote> quotes;

  const MandiQuotes({required this.priceDate, required this.quotes});

  factory MandiQuotes.fromJson(Map<String, dynamic> j) => MandiQuotes(
        priceDate: _date(j['price_date']),
        quotes: (j['quotes'] as List? ?? const [])
            .map((q) => MandiQuote.fromJson((q as Map).cast<String, dynamic>()))
            .toList(),
      );
}
