import 'package:cropsify/data/models/finance_model.dart';
import 'package:cropsify/data/models/task_comment_model.dart';
import 'package:cropsify/data/models/worker_performance_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('worker performance: months oldest first, gaps as nulls, the latest training', () {
    final p = WorkerPerformance.fromJson({
      'months': [
        {'month': '2026-10', 'avg_stars': null, 'ratings': 0, 'days_present': 0, 'days_late': 0, 'days_absent': 0, 'jobs_done': 0},
        {'month': '2026-11', 'avg_stars': 4.5, 'ratings': 2, 'days_present': 18, 'days_late': 2, 'days_absent': 1, 'jobs_done': 7},
      ],
      'latest_training': {'topics': ['pesticide_safety'], 'note': 'Sprayer calibration'},
    });
    expect(p.months.first.avgStars, isNull);
    expect(p.months.last.label, 'Nov 2026');
    expect(p.months.last.daysRecorded, 21);
    expect(p.latestTrainingTopics, ['pesticide_safety']);
    expect(trainingTopicLabels['pesticide_safety'], 'Pesticide safety');

    final r = WorkerRating.fromJson({'id': 'r1', 'stars': 3, 'feedback': null, 'training_topics': ['irrigation']});
    expect(r.feedback, isNull);
    expect(r.trainingTopics, ['irrigation']);
  });

  test('a hidden task comment keeps its place without its text', () {
    final c = TaskComment.fromJson({'id': 'c1', 'author_id': 'u1', 'author_name': 'Asad', 'body': null,
                                    'created_at': '2026-11-29T05:00:00.000Z'});
    expect(c.hidden, isTrue);
    expect(c.createdAt, isNotNull);
  });

  test('a crop cycle says whether its revenue is actual or projected', () {
    final report = CropCycleReport.fromJson({
      'cycles': [
        {'plan_id': 'p1', 'parcel_name': 'North', 'crop_name': 'Wheat', 'status': 'completed',
         'sowing_date': '2026-09-30', 'harvest_date': '2026-11-24', 'area_acres': 1.1,
         'cost_window': {'from': '2026-08-31', 'to': '2026-12-09'}, 'cost_pkr': 1234,
         'cost_by_category': [{'category': 'seed', 'amountPkr': 1234, 'count': 1}],
         'revenue': {'basis': 'projected', 'amountPkr': 526775}, 'profit_pkr': 525541,
         'profit_per_acre_pkr': 477765, 'sales': []},
      ],
      'comparison': [{'parcel_name': 'North', 'area_acres': 1.1, 'cost_pkr': 1234, 'cost_per_acre_pkr': 1122}],
    });
    final c = report.cycles.single;
    expect(c.revenue.isProjected, isTrue);
    expect(c.costByCategory.single.amountPkr, 1234);
    expect(c.costFrom, '2026-08-31');
    expect(report.comparison.single.costPerAcrePkr, 1122);
  });

  test('vendor performance, with no answers yet, has no on-time rate rather than 0%', () {
    final v = VendorPerformance.fromJson({'expenses': 3, 'deliveryAnswered': 0, 'onTimePct': null,
                                          'rejectedPct': 33, 'duplicatePct': 0});
    expect(v.onTimePct, isNull);
    expect(v.rejectedPct, 33);
    expect(VendorPerformance.fromJson(null).expenses, 0);
  });
}
