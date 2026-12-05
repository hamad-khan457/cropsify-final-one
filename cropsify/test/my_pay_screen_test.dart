import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/models/manager_pay_model.dart';
import 'package:cropsify/data/repositories/manager_repository.dart';
import 'package:cropsify/screens/my_pay_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';

/// GET /managers/me/pay with one parcel, optionally carrying a salary offer.
Map<String, dynamic> myPayJson({Map<String, dynamic>? proposal}) => {
      'assignments': [
        {
          'assignment': {
            'id': 'a1', 'parcelId': 'p1', 'parcelName': 'University', 'managerId': 'm1',
            'managerName': 'Ghina Ijaz', 'isActive': true, 'assignedAt': '2026-10-05T05:00:00Z',
          },
          'salary': {'monthlyPkr': 30000, 'basis': 'landowner', 'effectiveFrom': '2026-10-05'},
          'salaryProposal': proposal,
          'earnedPkr': 0, 'paidPkr': 0, 'owedPkr': 0,
          'rates': <Map<String, dynamic>>[], 'payments': <Map<String, dynamic>>[],
        },
      ],
      'totals': {'earnedPkr': 0, 'paidPkr': 0, 'owedPkr': 0, 'totalOwedPkr': 0},
      'payoutAccount': null,
    };

class _FakeManagers extends ManagerRepository {
  Map<String, dynamic>? proposal = {
    'id': 'sp1', 'monthlyPkr': 35000, 'basis': 'landowner', 'reason': 'Also runs the tubewell', 'status': 'pending',
  };
  final answers = <bool>[];

  @override
  Future<MyPay> myPay() async => MyPay.fromJson(myPayJson(proposal: proposal));

  @override
  Future<void> answerSalaryProposal(String assignmentId, {required bool accept, String? note}) async {
    answers.add(accept);
    proposal = null;
  }
}

Future<void> _pump(WidgetTester tester, _FakeManagers managers) async {
  tester.view.physicalSize = const Size(390, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider(
    create: (_) => AppState(managers: managers),
    child: MaterialApp(theme: buildAppTheme(), home: const MyPayScreen()),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a salary offer waits for the manager, who accepts it', (tester) async {
    final managers = _FakeManagers();
    await _pump(tester, managers);

    expect(find.text('PKR 35,000 a month'), findsOneWidget);
    expect(find.text('“Also runs the tubewell”'), findsOneWidget);

    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(managers.answers, [true]);
    expect(find.text('PKR 35,000 a month'), findsNothing);
  });

  testWidgets('declining asks first, then tells the server', (tester) async {
    final managers = _FakeManagers();
    await _pump(tester, managers);

    await tester.tap(find.text('Decline'));
    await tester.pumpAndSettle();
    expect(find.text('Decline the new salary?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Decline'));
    await tester.pumpAndSettle();
    expect(managers.answers, [false]);
  });
}
