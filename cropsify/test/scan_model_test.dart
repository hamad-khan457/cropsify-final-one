import 'package:flutter_test/flutter_test.dart';

import 'package:cropsify/data/models/scan_result_model.dart';

/// The two halves of the scan contract.
///
/// The model itself cannot be tested here — it needs a real interpreter and a
/// real photo — but the shape that crosses the wire can, and that is the part
/// that breaks silently. `backend/tests/wire-shape.test.js` asserts the same
/// contract from the other side.
void main() {
  ScanResultModel local() => ScanResultModel(
        disease: 'Wheat Yellow Rust',
        rawLabel: 'wheat__yellow_rust',
        confidence: 88.2,
        status: ScanStatus.danger,
        crop: 'wheat',
        scanTime: DateTime(2026, 9, 30, 10, 30),
        top5: const [
          ScanCandidate(
            disease: 'Wheat Yellow Rust',
            rawLabel: 'wheat__yellow_rust',
            confidence: 88.2,
            status: ScanStatus.danger,
          ),
          ScanCandidate(
            disease: 'Wheat Brown Rust',
            rawLabel: 'wheat__brown_rust',
            confidence: 7.4,
            status: ScanStatus.warning,
          ),
        ],
        openTopCrop: 'rice',
      );

  group('toSubmitJson — what scan.validators.js accepts', () {
    test('sends camelCase keys at the top level and snake_case inside top5', () {
      final json = local().toSubmitJson(parcelId: 'p-1');

      // The validator names these exactly. `rawLabel` camelCase at the top,
      // `raw_label` snake_case in the nested candidates — the asymmetry is real
      // and a "tidy-up" of either side is what this test exists to catch.
      expect(json.keys, containsAll(
          ['disease', 'rawLabel', 'confidence', 'status', 'crop', 'parcelId', 'top5']));
      expect((json['top5'] as List).first, containsPair('raw_label', 'wheat__yellow_rust'));
      expect(json['status'], 'danger');
    });

    test('omits parcelId entirely rather than sending null', () {
      // `body('parcelId').optional().isUUID()` rejects an explicit null.
      expect(local().toSubmitJson().containsKey('parcelId'), isFalse);
    });

    test('does not send openTopCrop — the server has no column for it', () {
      // It describes how this device reached the answer, not the answer.
      expect(local().toSubmitJson(parcelId: 'p-1').containsKey('openTopCrop'), isFalse);
    });

    test('flags a crop mismatch so the disease agent raises nothing on its own', () {
      // local() was conditioned on wheat while the open model favoured rice.
      expect(local().toSubmitJson(parcelId: 'p-1')['cropMismatch'], isTrue);
      final clean = ScanResultModel(
        disease: 'Wheat Yellow Rust', rawLabel: 'wheat__yellow_rust', confidence: 88.2,
        status: ScanStatus.danger, crop: 'wheat', scanTime: DateTime(2026, 9, 30));
      expect(clean.toSubmitJson(parcelId: 'p-1').containsKey('cropMismatch'), isFalse);
    });

    test('sends taskId only when the scan answers a task', () {
      expect(local().toSubmitJson(parcelId: 'p-1', taskId: 't-1')['taskId'], 't-1');
      expect(local().toSubmitJson(parcelId: 'p-1').containsKey('taskId'), isFalse);
    });
  });

  group('fromApi — what /scan/history returns', () {
    test('reads snake_case keys and a numeric confidence', () {
      final scan = ScanResultModel.fromApi({
        'id': 'scan-1',
        'parcel_id': 'p-1',
        'crop': 'wheat',
        'disease': 'Wheat Yellow Rust',
        'raw_label': 'wheat__yellow_rust',
        'confidence': 88.2,
        'status': 'danger',
        'top5': [
          {'disease': 'Wheat Yellow Rust', 'raw_label': 'wheat__yellow_rust',
           'confidence': 88.2, 'status': 'danger'},
        ],
        'created_at': '2026-09-30T05:30:00.000Z',
      });

      expect(scan.id, 'scan-1');
      expect(scan.parcelId, 'p-1');
      expect(scan.status, ScanStatus.danger);
      expect(scan.top5, hasLength(1));
      expect(scan.scanTime.isUtc, isFalse); // converted to local for display
    });

    test('falls back to warning on a status it does not recognise', () {
      final scan = ScanResultModel.fromApi({
        'disease': 'X', 'raw_label': 'x__y', 'confidence': 10, 'status': 'doomed',
      });
      // Never silently "healthy" — an unknown status must not read as all-clear.
      expect(scan.status, ScanStatus.warning);
    });
  });

  group('withServerId', () {
    test('keeps the local detail the server never saw', () {
      final saved = local().withServerId('scan-9', parcelId: 'p-2');

      expect(saved.id, 'scan-9');
      expect(saved.parcelId, 'p-2');
      // openTopCrop only exists on the device, so re-reading the response would
      // lose the one warning that makes a crop-conditioned result honest.
      expect(saved.openTopCrop, 'rice');
      expect(saved.crossesCrop, isTrue);
      expect(saved.top5, hasLength(2));
    });

    test('reads what the disease agent did from the response', () {
      final saved = local().withServerId('scan-9', parcelId: 'p-2', agent: {
        'action': 'treatment_task', 'task_id': 'task-3', 'risk_id': 'risk-1',
        'message': 'Treatment task sent to the manager.',
      });
      expect(saved.agentAction, 'treatment_task');
      expect(saved.agentTaskId, 'task-3');
      expect(saved.agentMessage, 'Treatment task sent to the manager.');
      expect(local().withServerId('scan-9').agentTaskId, isNull);
    });
  });
}
