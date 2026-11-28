import 'package:cropsify/data/models/task_report_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reads the report as the server sends it', () {
    final r = TaskReport.fromJson({
      'total': 10, 'approved': 6, 'cancelled': 1, 'overdue': 2, 'escalated': 1,
      'completionRate': 60, 'avg_hours_to_approve': '30.5', 'avgHoursToApprove': 30.5,
      'mostDelayed': [
        {'title': 'weekly irrigation', 'total': 3, 'escalated': 2, 'avgHours': '52.0'},
      ],
      'bySource': [
        {'source': 'landowner', 'total': 6, 'approved': 4},
        {'source': 'weather', 'total': 2, 'approved': 1},
      ],
    });
    expect(r.completionRate, 60);
    expect(r.avgHoursToApprove, 30.5);
    expect(r.open, 3);
    expect(r.mostDelayed.single.avgHours, 52.0);
    expect(r.bySource.map((s) => s.label), ['You', 'Weather agent']);
  });

  test('no tasks means no rate and no turnaround, not zeros', () {
    final r = TaskReport.fromJson({'total': 0, 'mostDelayed': [], 'bySource': []});
    expect(r.completionRate, isNull);
    expect(r.avgHoursToApprove, isNull);
    expect(r.mostDelayed, isEmpty);
  });
}
