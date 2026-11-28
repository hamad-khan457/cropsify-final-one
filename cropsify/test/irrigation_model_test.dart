import 'package:cropsify/data/models/irrigation_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// The shape `GET /weather/parcels/:id/irrigation` returns (weather.irrigation.js).
Map<String, dynamic> _plan() => {
      'status': 'ok',
      'message': null,
      'crop': 'Wheat',
      'stage': 'mid_season',
      'rainfed': false,
      'method': 'surface',
      'efficiency': 0.6,
      'balance': {'depletionMm': 58, 'readilyAvailableMm': 66, 'decision': 'soon'},
      'basis': 'Wheat used ~58 mm since the last watering on the calendar (2026-03-01).',
      'days': [
        {'date': '2026-03-10', 'label': 'today', 'action': 'watch', 'reason': '58 of 66 mm used.',
         'depletionMm': 58, 'readilyAvailableMm': 66, 'rainMm': 0, 'water': null},
        {'date': '2026-03-12', 'label': 'Thu, 12 Mar', 'action': 'irrigate', 'reason': 'Short.',
         'depletionMm': 69, 'readilyAvailableMm': 66, 'rainMm': 0,
         // pg DECIMALs and JSON numbers both arrive; strings must parse too.
         'water': {'netMm': 69, 'grossMm': '115', 'grossInches': 4.5, 'volumeM3': 931}},
      ],
      'next': {'date': '2026-03-12', 'netMm': 69, 'grossMm': 115},
      'calendar': [
        {'activityId': 'a1', 'title': 'Third irrigation', 'scheduledDate': '2026-03-15',
         'status': 'pending', 'taskId': null, 'verdict': 'move', 'suggestedDate': '2026-03-12',
         'reason': 'Bring it forward.'},
      ],
      'satellite': {'acquiredOn': '2026-03-07', 'ndmi': -0.1, 'reading': 'dry', 'agrees': true,
                    'note': 'Satellite canopy moisture on 2026-03-07: dry (NDMI -0.1).'},
      'limitations': ['Canal water comes by turn (warabandi).'],
    };

void main() {
  test('reads the schedule, the next watering and its amount', () {
    final p = IrrigationPlan.fromJson(_plan());
    expect(p.ok, isTrue);
    expect(p.days, hasLength(2));
    expect(p.next?.date, '2026-03-12');
    expect(p.next?.irrigate, isTrue);
    expect(p.next?.water?.grossMm, 115);
    expect(p.next?.water?.volumeM3, 931);
    expect(p.depletionMm, 58);
    expect(p.readilyAvailableMm, 66);
  });

  test('reads the calendar verdicts and the satellite check', () {
    final p = IrrigationPlan.fromJson(_plan());
    expect(p.calendar.single.verdict, 'move');
    expect(p.calendar.single.suggestedDate, '2026-03-12');
    expect(p.satellite?.reading, 'dry');
    expect(p.satellite?.agrees, isTrue);
    expect(p.limitations, hasLength(1));
  });

  test('a parcel with nothing to plan carries the reason, not a schedule', () {
    final p = IrrigationPlan.fromJson({
      'status': 'no_plan',
      'message': 'There is no active season on this parcel.',
      'days': [],
      'next': null,
      'calendar': [],
    });
    expect(p.ok, isFalse);
    expect(p.message, contains('no active season'));
    expect(p.next, isNull);
    expect(p.days, isEmpty);
  });

  test('scheduling says whether it added a watering or moved the calendar’s own', () {
    final added = IrrigationScheduled.fromJson({
      'created': true, 'movedFrom': null, 'taskId': 't1',
      'activity': {'scheduled_date': '2026-03-12'},
    });
    expect(added.created, isTrue);
    expect(added.scheduledDate, '2026-03-12');
    final moved = IrrigationScheduled.fromJson({
      'created': false, 'movedFrom': '2026-03-15', 'taskId': 't1',
      'activity': {'scheduled_date': '2026-03-12'},
    });
    expect(moved.created, isFalse);
    expect(moved.movedFrom, '2026-03-15');
  });
}
