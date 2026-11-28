import 'package:cropsify/data/models/scan_result_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// FR6.6 / ER26: below 60% a diagnosis is a guess, and the scan screen must
/// treat it as one — no treatment, a helpline instead.
void main() {
  ScanResultModel scan(double confidence) => ScanResultModel(
        disease: 'Wheat Leaf Rust',
        rawLabel: 'wheat__leaf_rust',
        confidence: confidence,
        status: ScanStatus.danger,
        scanTime: DateTime(2026, 10, 17),
      );

  test('the threshold is 60%, as the SRS sets it', () {
    expect(ScanResultModel.lowConfidenceBelow, 60.0);
  });

  test('just under the line is uncertain; on the line is not', () {
    expect(scan(59.9).isLowConfidence, isTrue);
    expect(scan(60.0).isLowConfidence, isFalse);
    expect(scan(91.3).isLowConfidence, isFalse);
    expect(scan(12.0).isLowConfidence, isTrue);
  });

  test('a scan read back from history is judged the same way', () {
    final fromApi = ScanResultModel.fromApi({
      'id': 'abc',
      'disease': 'Wheat Leaf Rust',
      'raw_label': 'wheat__leaf_rust',
      'confidence': 41.5,
      'status': 'danger',
      'created_at': '2026-10-17T05:00:00Z',
    });
    expect(fromApi.isLowConfidence, isTrue);
  });

  test('the flag survives being recorded on the server', () {
    expect(scan(45).withServerId('s1').isLowConfidence, isTrue);
  });
}
