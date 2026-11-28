import 'package:flutter_test/flutter_test.dart';

import 'package:cropsify/data/models/scan_result_model.dart';
import 'package:cropsify/data/models/scan_treatment_model.dart';
import 'package:cropsify/data/models/task_model.dart';

/// The wire shapes of `/scan/history` (with its treatment chain), `/scan/insights`
/// and `/scan/prevention`, as backend/src/modules/scan/scan.repository.js and
/// scan.service.js produce them.
void main() {
  test('a parcel history scan parses with its treatment chain in order', () {
    final scan = ScanResultModel.fromApi({
      'id': 's1',
      'parcel_id': 'p1',
      'disease': 'Wheat Yellow Rust',
      'raw_label': 'wheat__yellow_rust',
      'confidence': 91.4,
      'status': 'danger',
      'crop': 'wheat',
      'top5': [],
      'created_at': '2026-02-12T08:00:00Z',
      'scanned_by_name': 'Ali',
      'treatments': [
        {
          'id': 't1', 'scan_id': 's1', 'parcel_id': 'p1', 'method': 'chemical',
          'product': 'Propiconazole 25 EC', 'dose_text': '200 ml', 'applied_at': '2026-02-12T09:00:00Z',
          'applied_by_name': 'Ali', 'task_id': 'task1', 'rescan_task_id': 'task2',
          'followups': [
            {'id': 'f1', 'treatment_id': 't1', 'effectiveness': 3, 'rated_at': '2026-02-20T09:00:00Z'},
            {'id': 'f2', 'treatment_id': 't1', 'effectiveness': 5, 'photo_id': 'a1',
             'rated_at': '2026-02-27T09:00:00Z'},
          ],
        },
        {'id': 't2', 'scan_id': 's1', 'parcel_id': 'p1', 'method': 'cultural', 'followups': []},
      ],
    });

    expect(scan.scannedByName, 'Ali');
    expect(scan.treatments, hasLength(2));
    final t = scan.treatments.first;
    expect(t.method, TreatmentMethod.chemical);
    expect(t.summary, 'Propiconazole 25 EC — 200 ml');
    expect(t.rescanTaskId, 'task2');
    expect(t.latestFollowUp!.effectiveness, 5);
    expect(t.latestFollowUp!.effectivenessLabel, 'Cleared up');
    expect(scan.treatments.last.summary, 'Field practice');
  });

  test('a scan straight off the phone has no chain', () {
    final scan = ScanResultModel.fromApi({
      'id': 's2', 'disease': 'Rice Blast', 'raw_label': 'rice__blast', 'confidence': 80,
      'status': 'warning', 'top5': [],
    });
    expect(scan.treatments, isEmpty);
  });

  test('an insight carries the server summary as given', () {
    final i = ScanInsight.fromJson({
      'parcel_id': 'p1', 'parcel_name': 'Parcel B', 'raw_label': 'wheat__yellow_rust',
      'disease': 'Wheat Yellow Rust', 'season_type': 'Rabi', 'seen_in': 3, 'of_last': 4,
      'seasons': ['Rabi 2025-26', 'Rabi 2024-25', 'Rabi 2022-23'], 'recurring': true,
      'summary': 'Wheat Yellow Rust seen in 3 of the last 4 Rabi seasons scanned on Parcel B',
    });
    expect(i.recurring, isTrue);
    expect(i.seenIn, 3);
    expect(i.summary, contains('3 of the last 4 Rabi seasons'));
  });

  test('prevention groups by parcel and disease and keeps its limitations', () {
    final a = PreventionAdvice.fromJson({
      'items': [
        {'parcel_id': 'p1', 'raw_label': 'wheat__yellow_rust', 'disease': 'Rust', 'kind': 'prevention',
         'text': 'Sow resistant varieties.', 'basis': 'seen twice', 'recurring': true},
        {'parcel_id': 'p1', 'raw_label': 'wheat__yellow_rust', 'disease': 'Rust', 'kind': 'rotation',
         'text': 'Avoid wheat after wheat.', 'basis': 'seen twice', 'recurring': true},
        {'parcel_id': 'p2', 'raw_label': 'wheat__yellow_rust', 'disease': 'Rust', 'kind': 'prevention',
         'text': 'Sow resistant varieties.', 'basis': 'seen once', 'recurring': false},
      ],
      'limitations': ['Rotation advice is missing: the crop knowledge service could not be reached.'],
    });
    expect(a.byDisease, hasLength(2));
    expect(a.byDisease.values.first.last.isRotation, isTrue);
    expect(a.limitations, hasLength(1));
    expect(const PreventionAdvice().isEmpty, isTrue);
  });

  test('a task raised from a scan keeps the link', () {
    final t = TaskModel.fromJson({
      'id': 'task1', 'parcel_id': 'p1', 'title': 'Treat rust', 'priority': 'high',
      'status': 'in_progress', 'source': 'disease', 'scan_id': 's1',
    });
    expect(t.scanId, 's1');
    expect(t.source, 'disease');
  });
}
