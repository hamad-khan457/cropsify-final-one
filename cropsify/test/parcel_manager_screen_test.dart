import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/api/app_exception.dart';
import 'package:cropsify/data/models/auth_user.dart';
import 'package:cropsify/data/models/manager_model.dart';
import 'package:cropsify/data/models/manager_pay_model.dart';
import 'package:cropsify/data/models/task_model.dart';
import 'package:cropsify/data/models/task_report_model.dart';
import 'package:cropsify/data/models/payout_model.dart';
import 'package:cropsify/data/repositories/manager_repository.dart';
import 'package:cropsify/data/repositories/payout_repository.dart';
import 'package:cropsify/data/repositories/task_repository.dart';
import 'package:cropsify/screens/manager_detail_screen.dart';
import 'package:cropsify/screens/parcel_manager_screen.dart';
import 'package:cropsify/screens/tabs/managers_tab.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';

/// GET /managers/assignments/:id/pay, as the server returns it.
Map<String, dynamic> payJson({
  double owed = 9677.42,
  bool active = true,
  bool inApp = false,
  Map<String, dynamic>? proposal,
  List<Map<String, dynamic>>? rates,
}) =>
    {
      'inAppPayments': inApp,
      'salaryProposal': proposal,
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
      'rates': rates ??
          [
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
  bool inApp;
  Map<String, dynamic>? proposal;
  List<Map<String, dynamic>>? rates;
  final settled = <String>[];
  final payCalls = <String>[];
  final proposed = <double?>[];
  int withdrawn = 0;
  _FakeManagers({this.owed = 9677.42, this.inApp = false, this.rates});

  @override
  Future<ManagerPay> pay(String assignmentId) async {
    payCalls.add(assignmentId);
    return ManagerPay.fromJson(payJson(owed: owed, inApp: inApp, proposal: proposal, rates: rates));
  }

  @override
  Future<SalaryProposal> proposeSalary(String assignmentId,
      {double? monthlySalaryPkr, String? reason, bool followScale = false}) async {
    proposed.add(monthlySalaryPkr);
    proposal = {'id': 'sp1', 'monthlyPkr': monthlySalaryPkr, 'basis': 'landowner', 'reason': reason, 'status': 'pending'};
    return SalaryProposal.fromJson(proposal!);
  }

  @override
  Future<void> withdrawSalaryProposal(String assignmentId) async {
    withdrawn++;
    proposal = null;
  }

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

/// Records every Safepay checkout the screen opens.
class _FakePayouts extends PayoutRepository {
  final checkouts = <(String, bool)>[];

  @override
  Future<TransferCheckout> checkout(String assignmentId, {bool settle = false}) async {
    checkouts.add((assignmentId, settle));
    return const TransferCheckout(checkoutUrl: 'https://sandbox.example.test/checkout');
  }
}

class _FakeTasks extends TaskRepository {
  final reportFor = <String?>[];

  @override
  Future<TaskReport> report({String? parcelId}) async {
    reportFor.add(parcelId);
    return TaskReport.fromJson(
        {'total': 10, 'approved': 6, 'cancelled': 0, 'inReview': 1, 'overdue': 2, 'completionRate': 60});
  }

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

Future<void> _pump(WidgetTester tester, _FakeManagers managers,
    {_FakePayouts? payouts,
    Widget home = const ParcelManagerScreen(
        manager: _manager, assignmentId: 'a1', parcelId: 'p1', parcelName: 'University'),
    void Function(AppState app)? setUp}) async {
  tester.view.physicalSize = const Size(390, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider(
      create: (_) {
        final app = AppState(managers: managers, tasks: _FakeTasks(), payouts: payouts ?? _FakePayouts());
        setUp?.call(app);
        return app;
      },
      child: MaterialApp(theme: buildAppTheme(), home: home),
    ),
  );
  await tester.pumpAndSettle();
}

/// The vertical list of the tab on show (the tab view itself scrolls sideways).
final _list = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;

void main() {
  test('pay parses decimals as strings and keeps voided payments', () {
    final p = ManagerPay.fromJson(payJson());
    expect(p.areaAcres, 18.4);
    expect(p.rates.single.monthlyPkr, 30000);
    expect(p.payments.last.isVoided, isTrue);
    expect(p.payments.first.methodLabel, 'Mobile wallet');
    expect(p.isOwed, isTrue);
  });

  testWidgets('Payments tab: owed, salary and payments; Ratings tab: stats, reviews and tasks', (tester) async {
    await _pump(tester, _FakeManagers());

    expect(find.text('PKR 9,677'), findsWidgets); // owed band
    expect(find.text('PKR 30,000'), findsOneWidget); // salary card
    expect(find.text('Voided: Entered twice'), findsOneWidget);
    expect(find.text('Kept the canal schedule'), findsNothing); // on the other tab

    await tester.tap(find.text('RATINGS'));
    await tester.pumpAndSettle();
    expect(find.text('3/4'), findsOneWidget); // tasks done
    expect(find.text('Kept the canal schedule'), findsOneWidget);
    expect(find.text('Apply urea'), findsOneWidget);
    expect(find.text('Voided: Entered twice'), findsNothing);
  });

  testWidgets("shows the parcel's task report: completed, remaining, to review, overdue", (tester) async {
    await _pump(tester, _FakeManagers());
    expect(find.text('6 of 10 tasks completed'), findsOneWidget);
    expect(find.text('60%'), findsOneWidget);
    expect(find.text('Task report · University'.toUpperCase()), findsOneWidget);
    for (final label in ['Completed', 'Remaining', 'To review', 'Overdue']) {
      expect(find.textContaining(label), findsWidgets);
    }
    expect(find.text('6 Completed'), findsOneWidget);
    expect(find.text('4 Remaining'), findsOneWidget);
  });

  testWidgets('a manager on two parcels gets a switcher, and each parcel loads its own pay', (tester) async {
    final managers = _FakeManagers();
    await _pump(tester, managers,
        home: const ParcelManagerScreen(
          manager: _manager, assignmentId: 'a1', parcelId: 'p1', parcelName: 'University',
          parcels: [
            (assignmentId: 'a1', parcelId: 'p1', parcelName: 'University'),
            (assignmentId: 'a2', parcelId: 'p2', parcelName: 'Canal side'),
          ],
        ));
    expect(managers.payCalls, ['a1']);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Canal side'));
    await tester.pumpAndSettle();
    expect(managers.payCalls, ['a1', 'a2']);
    expect(find.text('CANAL SIDE'), findsOneWidget); // header subtitle
  });

  testWidgets('the Managers tab lists hired managers; Rating opens their detail on the Rating tab', (tester) async {
    await _pump(tester, _FakeManagers(),
        home: const Scaffold(body: ManagersTab()),
        setUp: (app) => app
          ..role = 'landowner'
          ..user = const AuthUser(id: 'u1', fullName: 'Owner', email: 'o@x.test', role: 'landowner')
          ..myManagers = [
            (
              manager: const ManagerModel(id: 'm1', fullName: 'Ghina Ijaz', assignmentId: 'a1', avgRating: 4.5, ratingCount: 2),
              parcelIds: ['p1'],
              parcelNames: ['University'],
              assignmentIds: ['a1'],
            ),
          ]);
    expect(find.text('Ghina Ijaz'), findsOneWidget);
    expect(find.text('Manages University'), findsOneWidget);
    expect(find.text('HIRED · 1'), findsOneWidget);

    await tester.tap(find.text('RATING'));
    await tester.pumpAndSettle();
    expect(find.text('HIRED MANAGER'), findsOneWidget);
    final review = find.textContaining('Kept the canal schedule');
    await tester.scrollUntilVisible(review, 200, scrollable: _list);
    expect(review, findsOneWidget);
  });

  group('manager detail', () {
    const detail = ManagerDetailScreen(
      manager: _manager,
      parcels: [(assignmentId: 'a1', parcelId: 'p1', parcelName: 'University')],
    );
    void signIn(AppState app) => app
      ..role = 'landowner'
      ..user = const AuthUser(id: 'u1', fullName: 'Owner', email: 'o@x.test', role: 'landowner');

    testWidgets('Change salary opens the salary sheet right there, not the old manager page', (tester) async {
      final managers = _FakeManagers();
      await _pump(tester, managers, home: detail, setUp: signIn);

      await tester.tap(find.text('CHANGE SALARY'));
      await tester.pumpAndSettle();
      expect(find.text('Propose a new salary'), findsOneWidget);
      expect(find.byType(ParcelManagerScreen), findsNothing);

      await tester.enterText(find.byType(TextField).first, '40000');
      await tester.tap(find.text('SEND TO GHINA'));
      await tester.pumpAndSettle();
      expect(managers.proposed, [40000]);
    });

    testWidgets('Pay & remove asks to pay what is owed and remove, right there', (tester) async {
      await _pump(tester, _FakeManagers(inApp: true), home: detail, setUp: signIn);

      await tester.tap(find.text('PAY & REMOVE'));
      await tester.pumpAndSettle();
      expect(find.text('Pay PKR 9,677 to Ghina and remove'), findsOneWidget);
      expect(find.text('PAY & REMOVE VIA SAFEPAY'), findsOneWidget);
      expect(find.byType(ParcelManagerScreen), findsNothing);
    });
  });

  testWidgets('while money is owed, "Pay & remove" pays through Safepay only — no cash option', (tester) async {
    final managers = _FakeManagers(inApp: true);
    final payouts = _FakePayouts();
    await _pump(tester, managers, payouts: payouts);

    final button = find.text('PAY PKR 9,677 & REMOVE');
    await tester.scrollUntilVisible(button, 200, scrollable: _list);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('I PAID THEM OUTSIDE THE APP'), findsNothing);

    await tester.tap(find.text('PAY TO GHINA VIA SAFEPAY'));
    // Not pumpAndSettle: the browser launch has no platform here, so its
    // spinner never stops.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(payouts.checkouts, [('a1', true)]); // a settlement checkout on Safepay
    expect(managers.settled, isEmpty); // never the offline settle
  });

  testWidgets('without Safepay switched on, an owed manager cannot be paid outside it', (tester) async {
    final managers = _FakeManagers();
    final payouts = _FakePayouts();
    await _pump(tester, managers, payouts: payouts);

    final button = find.text('PAY PKR 9,677 & REMOVE');
    await tester.scrollUntilVisible(button, 200, scrollable: _list);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(payouts.checkouts, isEmpty);
    expect(managers.settled, isEmpty);
  });

  testWidgets('the main payment is "Pay … to <manager> via Safepay"; cash is a small link', (tester) async {
    await _pump(tester, _FakeManagers(inApp: true));
    expect(find.text('PAY PKR 9,677 TO GHINA VIA SAFEPAY'), findsOneWidget);
    expect(find.textContaining('cash'), findsNothing);
    expect(find.text('RECORD A CASH PAYMENT'), findsNothing);
  });

  testWidgets('a salary change is sent to the manager, shown as waiting, and can be withdrawn', (tester) async {
    final managers = _FakeManagers();
    await _pump(tester, managers);

    await tester.tap(find.text('CHANGE'));
    await tester.pumpAndSettle();
    expect(find.text('Propose a new salary'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '35000');
    await tester.enterText(find.byType(TextField).last, 'Also runs the tubewell');
    await tester.tap(find.text('SEND TO GHINA'));
    await tester.pumpAndSettle();

    expect(managers.proposed, [35000]);
    expect(find.text('Waiting for Ghina to accept'), findsOneWidget);
    expect(find.text('PKR 30,000'), findsOneWidget); // the current salary is unchanged
    expect(find.text('CHANGE'), findsNothing); // one offer at a time

    await tester.tap(find.text('Withdraw offer'));
    await tester.pumpAndSettle();
    expect(managers.withdrawn, 1);
    expect(find.text('Waiting for Ghina to accept'), findsNothing);
  });

  testWidgets('salary history shows only the four most recent salaries', (tester) async {
    final rates = [
      for (var i = 0; i < 6; i++)
        {
          'id': 'r$i', 'monthly_salary_pkr': '${40000 - i * 1000}.00', 'basis': 'landowner',
          'effective_from': '2026-0${9 - i}-01', 'reason': 'Change $i',
        },
    ];
    await _pump(tester, _FakeManagers(rates: rates));
    expect(find.text('Change 0'), findsOneWidget);
    expect(find.text('Change 3'), findsOneWidget);
    expect(find.text('Change 4'), findsNothing);
    expect(find.text('Change 5'), findsNothing);
  });

  testWidgets('with nothing owed, it is a plain removal', (tester) async {
    await _pump(tester, _FakeManagers(owed: 0));
    await tester.scrollUntilVisible(find.text('REMOVE FROM PARCEL'), 200, scrollable: _list);
    expect(find.textContaining('Nothing is owed'), findsOneWidget);
  });
}
