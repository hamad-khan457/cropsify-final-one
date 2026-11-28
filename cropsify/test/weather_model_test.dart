import 'package:cropsify/data/models/farm_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ParcelWeatherSummary.fromJson', () {
    test('reads the switcher row, with DECIMAL temperatures as strings', () {
      final s = ParcelWeatherSummary.fromJson({
        'parcel_id': 'p1',
        'name': 'Alipur01',
        'location': 'Alipur, Islamabad',
        'temp_c': '27.90',
        'condition': 'partly cloudy',
        'condition_code': 'Clouds',
        'open_alerts': 2,
      });
      expect(s.parcelId, 'p1');
      expect(s.tempC, 27.9);
      expect(s.openAlerts, 2);
    });

    test('a parcel with no reading has no temperature, not zero', () {
      final s = ParcelWeatherSummary.fromJson(
          {'parcel_id': 'p2', 'name': 'Unmapped', 'temp_c': null, 'open_alerts': 0});
      expect(s.tempC, isNull);
      expect(s.condition, isNull);
    });
  });

  group('SprayWindow.fromJson', () {
    test('reads the best hours a day was rated by', () {
      final w = SprayWindow.fromJson({
        'date': '2026-10-15',
        'rating': 'safe',
        'reasons': ['Best 06:00–11:00: wind up to 9 km/h'],
        'windKmh': 20,
        'rainMm': 0,
        'rainProbabilityPct': 10,
        'bestWindow': {'from': '06:00', 'to': '11:00'},
      });
      expect(w.hasBestWindow, isTrue);
      expect('${w.bestFrom}–${w.bestTo}', '06:00–11:00');
    });

    test('a day rated on daily figures has no best window', () {
      final w = SprayWindow.fromJson(
          {'date': '2026-10-15', 'rating': 'unsafe', 'reasons': [], 'bestWindow': null});
      expect(w.hasBestWindow, isFalse);
    });
  });

  group('WeatherAdvisory.fromJson', () {
    test('reads the crop, stage, advice, water balance and calendar changes', () {
      final a = WeatherAdvisory.fromJson({
        'parcelId': 'p1',
        'crop': {'id': 'wheat', 'name': 'Wheat'},
        'stage': 'mid_season',
        'kc': 1.15,
        'general': false,
        'hasData': true,
        'advisories': [
          {
            'id': 'irrigate_soon',
            'kind': 'irrigation',
            'severity': 'medium',
            'title': 'Irrigate within 2 days',
            'detail': '60 of 80 mm used.',
            'basis': 'ET0 × Kc 1.15',
          },
        ],
        'waterBalance': {
          'decision': 'soon',
          'since': '2026-10-01',
          'cropUseMm': 70,
          'effectiveRainMm': 10,
          'depletionMm': 60,
          'readilyAvailableMm': 80,
          'daysUntilNeeded': 2,
        },
        'calendarChanges': [
          {
            'id': 'a1',
            'title': 'Top-dress urea',
            'activity_type': 'fertilisation',
            'original_date': '2026-10-14',
            'scheduled_date': '2026-10-16',
            'reschedule_reason': 'Moved: heavy rain',
          },
        ],
      });
      expect(a.cropName, 'Wheat');
      expect(a.stageLabel, 'Flowering & grain fill');
      expect(a.general, isFalse);
      expect(a.advisories.single.kind, 'irrigation');
      expect(a.waterBalance!.used, closeTo(.75, 1e-9));
      expect(a.calendarChanges.single.reason, 'Moved: heavy rain');
    });

    test('general advice has no crop and no water balance', () {
      final a = WeatherAdvisory.fromJson({
        'parcelId': 'p1',
        'crop': null,
        'stage': null,
        'general': true,
        'hasData': true,
        'advisories': [],
        'waterBalance': null,
        'calendarChanges': [],
      });
      expect(a.cropName, isNull);
      expect(a.waterBalance, isNull);
      expect(a.stageLabel, isNull);
    });
  });

  group('WeatherHistory.fromJson', () {
    test('reads totals, months, seasons and this season against normal', () {
      final h = WeatherHistory.fromJson({
        'from': '2025-10-14',
        'to': '2026-10-14',
        'days': [
          {'day': '2026-10-13', 'avgTempC': '24.1', 'minTempC': 19, 'maxTempC': 29,
           'rainMm': 0, 'source': 'archive'},
        ],
        'months': [
          {'month': '2026-09', 'rainMm': 41.5, 'meanTempC': 29, 'maxTempC': 36,
           'minTempC': 22, 'daysRecorded': 30},
        ],
        'totals': {'daysRecorded': 365, 'rainMm': 512.4, 'rainyDays': 41,
                   'meanTempC': 24.3, 'maxTempC': 46, 'minTempC': 2},
        'seasons': [
          {'cropName': 'Wheat', 'season': 'rabi', 'year': 2026, 'yieldMds': '41.00',
           'rainMm': 88, 'meanTempC': 17, 'daysRecorded': 181, 'complete': true},
        ],
        'thisSeason': {'season': 'kharif', 'from': '2026-05-01', 'to': '2026-10-13',
                       'rainMm': 310, 'meanTempC': 31, 'normalRainMm': 520,
                       'normalMeanTempC': 30.2, 'rainDiffPct': -40, 'tempDiffC': 0.8,
                       'comparedSeasons': [2025, 2024]},
      });
      expect(h.daysRecorded, 365);
      expect(h.days.single.avgTempC, 24.1);
      expect(h.months.single.rainMm, 41.5);
      expect(h.seasons.single.yieldMds, 41);
      expect(h.thisSeason!.rainDiffPct, -40);
      expect(h.thisSeason!.comparedSeasons, [2025, 2024]);
    });

    test('nothing to compare against is null, not zero', () {
      final h = WeatherHistory.fromJson({
        'from': '2026-09-14', 'to': '2026-10-14', 'days': [], 'months': [],
        'totals': {'daysRecorded': 0, 'rainMm': 0, 'rainyDays': 0},
        'seasons': [],
        'thisSeason': {'season': 'kharif', 'from': '2026-05-01', 'to': '2026-10-13',
                       'rainMm': 0, 'rainDiffPct': null, 'comparedSeasons': []},
      });
      expect(h.meanTempC, isNull);
      expect(h.thisSeason!.rainDiffPct, isNull);
      expect(h.thisSeason!.normalRainMm, isNull);
    });
  });
}
