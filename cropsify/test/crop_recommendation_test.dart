import 'package:cropsify/data/models/crop_recommendation.dart';
import 'package:flutter_test/flutter_test.dart';

/// The accept response for a Faisalabad wheat parcel, as the backend sends it.
Map<String, dynamic> _accepted({bool needsManager = false}) => {
      'id': 'rec-1',
      'parcelId': 'parcel-1',
      'resolution': {'district': 'Faisalabad', 'province': 'Punjab'},
      'recommendations': [
        {
          'rank': 1,
          'crop_id': 'wheat',
          'crop_name': 'Wheat',
          'match_percent': 88,
          'suitability': {'score': 0.9, 'rating': 'primary', 'reasons': ['dominant crop']},
          'yield_estimate': {
            'kg_per_acre': 1548.4,
            'maunds_per_acre': 38.71,
            'p10_kg_per_acre': 1088.0,
            'p90_kg_per_acre': 2031.0,
            'method': 'wheat_model',
            'wheat_model': {'mode': 'trend_only', 'ratio': 1.0},
            'harvest_year': 2027,
          },
          'economics': {
            'price_pkr_per_40kg': 4000,
            'input_cost_pkr_per_acre': 90000,
            'gross_revenue_pkr_per_acre': 154840,
            'input_cost_is_placeholder': true,
            'profit_pkr_per_acre': 64840,
            'parcel': {
              'area_acres': 10,
              'production_40kg': 387.1,
              'input_cost_pkr': 900000,
              'gross_revenue_pkr': 1548400,
              'profit_pkr': 648400,
            },
          },
        },
      ],
      'plan': {'id': 'plan-1', 'status': needsManager ? 'awaiting_manager' : 'active'},
      'planStatus': needsManager ? 'awaiting_manager' : 'active',
      'needsManager': needsManager,
      'tasksCreated': needsManager ? 0 : 3,
      'planConflict': null,
    };

void main() {
  test('reads the yield method, range and parcel production', () {
    final wheat = CropRecommendation.fromJson(_accepted()).crops.single;
    expect(wheat.maundsPerAcre, 38.71);
    expect(wheat.lowMaundsPerAcre, closeTo(27.2, 0.001));
    expect(wheat.highMaundsPerAcre, closeTo(50.775, 0.001));
    expect(wheat.yieldMethod, 'wheat_model');
    // trend_only: the model's weather ratio is not applied, so not "Wheat model".
    expect(wheat.yieldMethodLabel, 'District trend');
    expect(wheat.revenuePerAcre, 154840);
    expect(wheat.inputCostIsPlaceholder, isTrue);
    expect(wheat.harvestYear, 2027);
    expect(wheat.parcelProduction40kg, 387.1);
    expect(wheat.parcelRevenue, 1548400);
  });

  test('a season started with a manager', () {
    final rec = CropRecommendation.fromJson(_accepted());
    expect(rec.planId, 'plan-1');
    expect(rec.planStatus, 'active');
    expect(rec.needsManager, isFalse);
    expect(rec.tasksCreated, 3);
  });

  test('a season waiting for a manager', () {
    final rec = CropRecommendation.fromJson(_accepted(needsManager: true));
    expect(rec.planStatus, 'awaiting_manager');
    expect(rec.needsManager, isTrue);
    expect(rec.tasksCreated, 0);
  });

  test('a suggestion made when a season ended says so; one asked for does not (FR2.14)', () {
    expect(CropRecommendation.fromJson({..._accepted(), 'trigger': 'season_end'}).isSeasonEndSuggestion,
        isTrue);
    expect(CropRecommendation.fromJson(_accepted()).isSeasonEndSuggestion, isFalse);
  });

  test('a parcel placed by district name has nothing to explain', () {
    final rec = CropRecommendation.fromJson({
      ..._accepted(),
      'resolution': {'district': 'Islamabad', 'province': 'Islamabad Capital Territory', 'method': 'district name'},
      'warnings': ['input cost per acre for Wheat is the starter data\'s indicative figure'],
    });
    expect(rec.notices, isEmpty);
  });

  test('a parcel placed by its map position says so in plain words', () {
    final rec = CropRecommendation.fromJson({
      ..._accepted(),
      'resolution': {
        'district': 'Islamabad',
        'province': 'Islamabad Capital Territory',
        'method': 'boundary centroid, nearest district centroid',
        'distance_km': 14.2,
        'other_districts': ['Rawalpindi'],
      },
    });
    expect(rec.notices, [
      'Planned for Islamabad, the district nearest the parcel on the map. If that is wrong, '
          'add the district name to the parcel\'s location.',
      'Part of this parcel lies nearer Rawalpindi; it was planned as Islamabad.',
    ]);
  });

  test('a far-off placement is called a rough guide', () {
    final rec = CropRecommendation.fromJson({
      ..._accepted(),
      'resolution': {'district': 'Gwadar', 'province': 'Balochistan', 'method': 'nearest district centroid', 'distance_km': 300},
    });
    expect(rec.notices.single, contains('rough guide'));
  });

  test('a placeholder or stale price is said beside the crop', () {
    Map<String, dynamic> withStatus(String status) {
      final j = _accepted();
      final crop = (j['recommendations'] as List).single as Map<String, dynamic>;
      (crop['economics'] as Map<String, dynamic>)['price_status'] = status;
      return j;
    }

    String? caveat(String status) => CropRecommendation.fromJson(withStatus(status)).crops.single.priceCaveat;
    expect(caveat('placeholder'), 'market price is a placeholder');
    expect(caveat('stale'), 'market price is out of date');
    expect(caveat('live'), isNull);
    expect(CropRecommendation.fromJson(_accepted()).crops.single.parcelAcres, 10);
  });

  test('an older response without the new fields still parses', () {
    final rec = CropRecommendation.fromJson({
      'id': 'rec-2',
      'parcelId': 'parcel-1',
      'recommendations': [
        {
          'rank': 1,
          'crop_id': 'maize',
          'crop_name': 'Maize',
          'yield_estimate': {'kg_per_acre': 1200, 'maunds_per_acre': 30},
        },
      ],
    });
    final maize = rec.crops.single;
    expect(maize.yieldMethodLabel, isNull);
    expect(maize.lowMaundsPerAcre, isNull);
    expect(rec.needsManager, isFalse);
    expect(rec.planStatus, isNull);
  });
}
