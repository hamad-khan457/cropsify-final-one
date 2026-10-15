import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/api/app_exception.dart';
import 'package:cropsify/data/models/manager_model.dart';
import 'package:cropsify/data/models/manager_pay_model.dart';
import 'package:cropsify/data/models/task_model.dart';
import 'package:cropsify/data/repositories/manager_repository.dart';
import 'package:cropsify/data/repositories/task_repository.dart';
import 'package:cropsify/screens/parcel_manager_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';

/// GET /managers/assignments/:id/pay, as the server returns it.
Map<String, dynamic> payJson({double owed = 9677.42, bool active = true}) => {
      'assignment': {
        'id': 'a1', 'parcelId': 'p1', 'parcelName': 'University', 'managerId': 'm1',
        'managerName': 'Ghina Ijaz', 'managerPhone': '03001234567', 'isActive': active,
        'assignedAt': '2026-10-05T05:00:00Z', 'revokedAt': null, 'areaAcres': '18.400',
      },
      'salary': {'monthlyPkr': 30000, 'basis': 'scale', 'effectiveFrom': '2026-10-05', 'reason': null},
      'suggested': {'monthlySalaryPkr': 30000, 'areaAcres': 18.4},
      'earnedPkr': owed + 5000,
      'paidPkr': 5000,
      'owedPkr': owed,
      'months': [
        {'month': '2026-10', 'days': 10, 'salariedDays': 10, 'earnedPkr': owed + 5000},
      ],
      'rates': [
        {'id': 'r1', 'monthly_salary_pkr': '30000.00', 'basis': 'scale', 'effective_from': '2026-10-05'},
      ],
      'payments': [
        {'id': 'pay1', 'amount_pkr': '5000.00', 'paid_on': '2026-10-10', 'method': 'mobile_wallet',
         'note': 'first week', 'is_settlement': false, 'voided_at': null},
        {'id': 'pay2', 'amount_pkr': '2000.00', 'paid_on': '2026-10-09', 'method': 'cash',
         'is_settlement': false, 'voided_at': '2026-10-09T10:00:00Z', 'void_reason': 'Entered twice'},
      ],
    };

class _FakeManagers extends ManagerRepository {
  double owed;
  final settled = <String>[];
  _FakeManagers({this.owed = 9677.42});

  @override
  Future<ManagerPay> pay(String assignmentId) async => ManagerPay.fromJson(payJson(owed: owed));

  @override
  Future<ManagerPerformance> performance(String managerId, {String? parcelId}) async =>
      ManagerPerformance.fromJson({
        'managerId': managerId, 'score': 80,
        'scoreBasis': {'coverage': 0.4, 'measuredComponents': ['taskCompletion']},
        'components': <String, dynamic>{},
        'tasks': {'total': 4, 'approved': 3, 'on_time': 3, 'escalated': 0},
        'ratings': {'avgStars': 4.5, 'count': 2},
      });

  @override
  Future<List<ManagerReview>> reviews(String managerId, {String? parcelId}) async => [
        ManagerReview.fromJson({'month': '2026-09-01', 'stars': 4, 'note': 'Kept the canal schedule'}),
      ];

  @override
  Future<void> settle(String assignmentId, {required String method, String? note, String? receiptAttachmentId}) async {
    settled.add(assignmentId);
  }

  @override
  Future<void> revokeAssignment(String assignmentId) async {
    if (owed > 0) {
      throw const AppException('Ghina Ijaz is still owed Rs 9,677.', statusCode: 409, code: 'UNPAID_SALARY');
    }
  }
}

class _FakeTasks extends TaskRepository {
  @override
  Future<List<TaskModel>> list({
    String? parcelId,
    List<String>? statuses,
    String? assignedTo,
    bool overdueOnly = false,
    int limit = 50,
    int offset = 0,
  }) async =>
      [
        TaskModel.fromJson({
          'id': 't1', 'parcel_id': 'p1', 'title': 'Apply urea', 'priority': 'high',
          'status': 'approved', 'source': 'manual', 'created_at': '2026-10-08T05:00:00Z',
          'due_at': '2026-10-12T05:00:00Z',
        }),
      ];
}

const _manager = ManagerModel(id: 'm1', fullName: 'Ghina Ijaz', assignmentId: 'a1');

Future<void> _pump(WidgetTester tester, _FakeManagers managers) async {
  tester.view.physicalSize = const Size(390, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider(
      create: (_) => AppState(managers: managers, tasks: _FakeTasks()),
      child: MaterialApp(
        theme: buildAppTheme(),
        home: const ParcelManagerScreen(
            manager: _manager, assignmentId: 'a1', parcelId: 'p1', parcelName: 'University'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('pay parses decimals as strings and keeps voided payments', () {
    final p = ManagerPay.fromJson(payJson());
    expect(p.areaAcres, 18.4);
    expect(p.rates.single.monthlyPkr, 30000);
    expect(p.payments.last.isVoided, isTrue);
    expect(p.payments.first.methodLabel, 'Mobile wallet');
    expect(p.isOwed, isTrue);
  });

  testWidgets('shows salary, owed, payments, tasks and reviews', (tester) async {
    await _pump(tester, _FakeManagers());

    expect(find.text('PKR 9,677'), findsWidgets); // owed band
    expect(find.text('PKR 30k'), findsOneWidget); // salary stat
    expect(find.text('3/4'), findsOneWidget); // tasks done
    expect(find.text('Voided: Entered twice'), findsOneWidget);
    expect(find.text('Apply urea'), findsOneWidget);
    expect(find.text('Kept the canal schedule'), findsOneWidget);
  });

  testWidgets('while money is owed, removal is "Pay & remove" and settles', (tester) async {
    final managers = _FakeManagers();
    await _pump(tester, managers);

    final button = find.text('PAY PKR 9,677 & REMOVE');
    await tester.scrollUntilVisible(button, 200);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Pay & remove Ghina Ijaz'), findsOneWidget);

    await tester.tap(find.text('PAY PKR 9,677 & REMOVE').last);
    await tester.pumpAndSettle();
    expect(managers.settled, ['a1']);
  });

  testWidgets('with nothing owed, it is a plain removal', (tester) async {
    await _pump(tester, _FakeManagers(owed: 0));
    await tester.scrollUntilVisible(find.text('REMOVE FROM PARCEL'), 200);
    expect(find.textContaining('Nothing is owed'), findsOneWidget);
  });
}
