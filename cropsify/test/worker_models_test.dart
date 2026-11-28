import 'package:flutter_test/flutter_test.dart';
import 'package:cropsify/data/models/task_model.dart';
import 'package:cropsify/data/models/worker_model.dart';
import 'package:cropsify/models.dart';

/// The worker's own screens read two things that were wrong before: whether
/// they are on the farm right now, and which jobs are theirs.
void main() {
  group('WorkerModel.isCheckedInNow', () {
    Map<String, dynamic> row({String? status, String? inAt, String? outAt}) => {
          'id': 'w1',
          'parcel_id': 'p1',
          'full_name': 'Abdul Rehman',
          'daily_wage_pkr': '900.00',
          'today_status': status,
          'today_check_in': inAt,
          'today_check_out': outAt,
        };

    test('is true between check-in and check-out', () {
      final w = WorkerModel.fromJson(row(status: 'present', inAt: '2026-10-02T03:00:00Z'));
      expect(w.isCheckedInNow, isTrue);
    });

    test('is false after check-out, though the worker was present today', () {
      // isPresentToday stays true all day; offering a second check-out here is
      // what the server refuses with a 422.
      final w = WorkerModel.fromJson(row(
          status: 'present', inAt: '2026-10-02T03:00:00Z', outAt: '2026-10-02T12:00:00Z'));
      expect(w.isPresentToday, isTrue);
      expect(w.isCheckedInNow, isFalse);
    });

    test('is false with no attendance today', () {
      expect(WorkerModel.fromJson(row()).isCheckedInNow, isFalse);
    });
  });

  group('WorkerJobModel', () {
    final json = <String, dynamic>{
      'id': 's1',
      'task_id': 't1',
      'title': 'Weed the east block',
      'details': 'Rows 1 to 12',
      'is_done': false,
      'task_title': 'Clear weeds before urea',
      'task_status': 'in_progress',
      'priority': 'high',
      'due_at': '2026-10-05T09:00:00.000Z',
      'parcel_name': 'Plot A',
    };

    test('maps to a live worker job keyed by the subtask id', () {
      final t = WorkerJobModel.fromJson(json).toWorkerTask();
      expect(t.id, 's1');
      expect(t.live, isTrue);
      expect(t.titleEn, 'Weed the east block');
      expect(t.parcelEn, 'Plot A');
      expect(t.priority, Priority.high);
      expect(t.status, TaskStatus.assigned);
      expect(t.insEn, contains('Rows 1 to 12'));
    });

    test('carries the task’s directions link to the worker, and none without one (M3 FE-4)', () {
      const link = 'https://www.google.com/maps/dir/?api=1&destination=31.420000,73.080000';
      expect(WorkerJobModel.fromJson({...json, 'navigate_url': link}).toWorkerTask().navigateUrl, link);
      expect(WorkerJobModel.fromJson(json).toWorkerTask().navigateUrl, isNull);
    });

    test('a done job reads as done, and an approved task as approved', () {
      expect(WorkerJobModel.fromJson({...json, 'is_done': true}).toWorkerTask().status,
          TaskStatus.done);
      expect(
          WorkerJobModel.fromJson({...json, 'is_done': true, 'task_status': 'approved'})
              .toWorkerTask()
              .status,
          TaskStatus.approved);
    });
  });

  group('WorkerCandidate', () {
    test('reads a directory row, with decimals that arrive as strings', () {
      final w = WorkerCandidate.fromJson({
        'id': 'u1',
        'full_name': 'Abdul Rehman',
        'location': 'Shujabad, Multan',
        'skills': ['Sprayer', ''],
        'years_experience': 4,
        'is_available': true,
        'avg_rating': '4.5',
        'rating_count': 2,
        'active_farms': 1,
        'hired_parcels': ['Worker plot'],
        'in_region': true,
      });
      expect(w.skills, ['Sprayer']);
      expect(w.avgRating, 4.5);
      expect(w.isHired, isTrue);
      expect(w.inRegion, isTrue);
      expect(w.initials, 'AR');
    });

    test('an unknown worker is available, unrated and hired nowhere', () {
      final w = WorkerCandidate.fromJson({'id': 'u2', 'full_name': 'Imran'});
      expect(w.isAvailable, isTrue);
      expect(w.avgRating, isNull);
      expect(w.isHired, isFalse);
      expect(w.location, isNull);
    });

    test('only an explicit false makes someone unavailable', () {
      expect(WorkerCandidate.fromJson({'id': 'u3', 'is_available': false}).isAvailable, isFalse);
      expect(WorkerProfile.fromJson({'is_available': false}).isAvailable, isFalse);
      expect(WorkerProfile.fromJson({}).isAvailable, isTrue);
    });
  });
}
