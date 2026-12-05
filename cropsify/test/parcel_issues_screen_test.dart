import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/ml/treatment_guide.dart';
import 'package:cropsify/data/models/auth_user.dart';
import 'package:cropsify/data/models/scan_result_model.dart';
import 'package:cropsify/screens/parcel_issues_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';

ScanResultModel _scan(String disease, String label, double confidence, String status) =>
    ScanResultModel.fromApi({
      'id': 's-$label', 'parcel_id': 'p1', 'crop': 'wheat', 'disease': disease, 'raw_label': label,
      'confidence': confidence, 'status': status, 'created_at': '2026-11-20T06:05:00Z',
    });

final _rust = _scan('Brown rust', 'wheat__brown_rust', 87, 'danger');
final _guess = _scan('Leaf spot', 'wheat__leaf_spot', 41, 'warning');

Future<void> _cards(WidgetTester tester, List<ScanResultModel> scans) async {
  tester.view.physicalSize = const Size(640, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  // The guide is a bundled asset read with real I/O, which the test clock does
  // not wait for; load it once outside it, as the singleton then keeps it.
  await tester.runAsync(() => TreatmentGuide().forLabel('wheat__brown_rust'));
  final app = AppState()
    ..user = const AuthUser(id: 'u1', fullName: 'Owner', email: 'o@x.test', role: 'landowner')
    ..role = 'landowner';
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: app,
    child: MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(body: ListView(children: [for (final s in scans) ScanIssueCard(scan: s)])),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a card shows the disease, when it was scanned and the confidence score', (tester) async {
    await _cards(tester, [_rust]);
    expect(find.text('Brown rust'), findsOneWidget);
    expect(find.text('Scanned ${scanWhen(_rust.scanTime)}'), findsOneWidget);
    expect(find.text('87%'), findsOneWidget);
    expect(find.byType(ScanIssueCard), findsOneWidget); // the score is the pill above
  });

  testWidgets('tapping it shows the score and what Cropsify suggests', (tester) async {
    await _cards(tester, [_rust]);
    await tester.tap(find.text('Brown rust'));
    await tester.pumpAndSettle();

    expect(find.byType(ScanIssueScreen), findsOneWidget);
    expect(find.text('Confidence score'), findsOneWidget);
    expect(find.text('87%'), findsOneWidget);
    expect(find.text('Cropsify suggests'), findsOneWidget);
    expect(find.text('Treatment — step by step'), findsOneWidget);
    expect(find.text('Wheat rusts (yellow/stripe, brown/leaf)'), findsOneWidget);
  });

  testWidgets('an uncertain scan says so and suggests no treatment', (tester) async {
    await _cards(tester, [_guess]);
    expect(find.textContaining('not sure'), findsOneWidget);
    await tester.tap(find.text('Leaf spot'));
    await tester.pumpAndSettle();

    expect(find.text('Not sure'), findsOneWidget);
    expect(find.textContaining('not sure enough to suggest a treatment'), findsOneWidget);
    expect(find.text('Treatment — step by step'), findsNothing);
  });
}
