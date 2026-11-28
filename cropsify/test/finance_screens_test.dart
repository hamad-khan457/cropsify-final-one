import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/api/app_exception.dart';
import 'package:cropsify/data/models/auth_user.dart';
import 'package:cropsify/data/models/finance_model.dart';
import 'package:cropsify/data/models/parcel_model.dart';
import 'package:cropsify/data/repositories/finance_repository.dart';
import 'package:cropsify/data/repositories/parcel_repository.dart';
import 'package:cropsify/screens/budget_editor_screen.dart';
import 'package:cropsify/screens/tabs/finance_tab.dart';
import 'package:cropsify/screens/vendors_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';

/// A budget row as GET /finance/budgets returns it: spend and utilisation are
/// the server's, which is what the editor must show after saving.
Map<String, dynamic> budgetJson(String id,
        {double amount = 100000, double spent = 30000, int threshold = 80, String season = 'Rabi 2026-27'}) =>
    {
      'id': id, 'parcel_id': 'p1', 'parcel_name': 'East block', 'season': season,
      'amount_pkr': '$amount', 'spent_pkr': '$spent', 'pending_pkr': '0',
      'remaining_pkr': amount - spent, 'utilisation_pct': (spent * 100 / amount).round(),
      'projected_pct': (spent * 100 / amount).round(), 'alert_threshold_pct': threshold,
      'over_threshold': false,
    };

class _FakeParcels extends ParcelRepository {
  @override
  Future<List<ParcelModel>> getMyParcels() async =>
      [const ParcelModel(id: 'p1', name: 'East block')];
}

class _FakeFinance extends FinanceRepository {
  final budgetRows = <Map<String, dynamic>>[];
  final vendorRows = <Map<String, dynamic>>[
    {'id': 'v1', 'name': 'Khan Agri Store', 'phone': '03001234567', 'payment_terms': '30 days',
     'total_spent': '27000.00', 'purchase_count': 2},
  ];
  AppException? setError;
  AppException? emailError;
  ({double? amount, int? pct})? updated;
  Map<String, String?>? added;
  String? removed;
  ({String? parcelId, String? season, String format})? emailed;

  @override
  Future<List<ExpenseModel>> expenses({String? parcelId, String? status, String? category, int limit = 50}) async =>
      const [];

  @override
  Future<FinanceSummary> summary({String? parcelId, String? season}) async => FinanceSummary.fromJson({
        'approvedPkr': 0, 'pendingPkr': 0, 'rejectedPkr': 0, 'pendingCount': 0, 'flaggedCount': 0,
        'allocatedPkr': 0, 'remainingPkr': 0, 'byCategory': const [], 'budgets': budgetRows,
      });

  @override
  Future<BudgetModel> setBudget({
    required String parcelId,
    required String season,
    required double amountPkr,
    int alertThresholdPct = 80,
  }) async {
    if (setError != null) throw setError!;
    // The server already counts approved spend against the new budget.
    final row = budgetJson('b-new', amount: amountPkr, threshold: alertThresholdPct, season: season);
    budgetRows.add(row);
    return BudgetModel.fromJson(row);
  }

  @override
  Future<BudgetModel> updateBudget(String id, {double? amountPkr, int? alertThresholdPct}) async {
    updated = (amount: amountPkr, pct: alertThresholdPct);
    final i = budgetRows.indexWhere((b) => b['id'] == id);
    budgetRows[i] = budgetJson(id, amount: amountPkr!, threshold: alertThresholdPct!);
    return BudgetModel.fromJson(budgetRows[i]);
  }

  @override
  Future<List<VendorModel>> vendors() async => vendorRows.map(VendorModel.fromJson).toList();

  @override
  Future<VendorModel> addVendor({required String name, String? phone, String? paymentTerms, String? notes}) async {
    added = {'name': name, 'phone': phone, 'paymentTerms': paymentTerms, 'notes': notes};
    final row = {'id': 'v2', 'name': name, 'phone': phone, 'payment_terms': paymentTerms};
    vendorRows.add(row);
    return VendorModel.fromJson(row);
  }

  @override
  Future<void> removeVendor(String id) async {
    removed = id;
    vendorRows.removeWhere((v) => v['id'] == id);
  }

  @override
  Future<VendorHistory> vendorHistory(String id) async => VendorHistory.fromJson({
        'vendor': vendorRows.first,
        'purchases': [
          {'id': 'e1', 'parcel_name': 'East block', 'category': 'fertiliser', 'amount_pkr': 15000,
           'description': 'Three bags of DAP for the east block', 'submitted_at': '2026-10-10T05:00:00Z'},
        ],
        'byCategory': [
          {'category': 'fertiliser', 'count': 2, 'totalPkr': 27000, 'avgPkr': 13500,
           'minPkr': 12000, 'maxPkr': 15000},
        ],
      });

  @override
  Future<FinanceReportReceipt> emailReport(
      {String? parcelId, String? season, String format = 'csv'}) async {
    if (emailError != null) throw emailError!;
    emailed = (parcelId: parcelId, season: season, format: format);
    return const FinanceReportReceipt(sentTo: 'owner@example.test', count: 4, approvedPkr: 42000);
  }
}

Future<AppState> _pump(WidgetTester tester, _FakeFinance finance, Widget home) async {
  // Wider than a phone: the test font draws every glyph a full em wide.
  tester.view.physicalSize = const Size(640, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final app = AppState(finance: finance, parcels: _FakeParcels())
    ..role = 'landowner'
    ..user = const AuthUser(id: 'u1', fullName: 'Owner', email: 'o@x.test', role: 'landowner');
  await app.loadParcels();
  await app.loadFinance();
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: app,
    child: MaterialApp(theme: buildAppTheme(), home: Scaffold(body: home)),
  ));
  await tester.pumpAndSettle();
  return app;
}

void main() {
  test('the suggested season follows the server’s Rabi/Kharif split in Pakistan time', () {
    expect(suggestedSeason(DateTime.utc(2026, 10, 23)), 'Rabi 2026-27');
    expect(suggestedSeason(DateTime.utc(2027, 2, 1)), 'Rabi 2026-27');
    expect(suggestedSeason(DateTime.utc(2027, 5, 1)), 'Kharif 2027');
    // 22:00 UTC on 31 March is already April in Karachi.
    expect(suggestedSeason(DateTime.utc(2027, 3, 31, 22)), 'Kharif 2027');
  });

  group('budget editor', () {
    testWidgets('allocates, then shows the server’s figures rather than its own', (tester) async {
      final finance = _FakeFinance();
      await _pump(tester, finance, const BudgetEditorScreen());

      await tester.enterText(find.widgetWithText(TextField, '250000'), '100000');
      await tester.tap(find.text('ALLOCATE BUDGET'));
      await tester.pumpAndSettle();

      // 30,000 was spent according to the server; the phone never computes it.
      expect(find.text('PKR 30,000'), findsOneWidget);
      expect(find.text('PKR 70,000'), findsOneWidget);
      expect(find.text('30%'), findsOneWidget);
    });

    testWidgets('shows the server’s field error under the field', (tester) async {
      final finance = _FakeFinance()
        ..setError = const AppException('Validation failed', statusCode: 422,
            fieldErrors: [{'field': 'amountPkr', 'message': 'amountPkr must be a positive amount'}]);
      await _pump(tester, finance, const BudgetEditorScreen());

      await tester.enterText(find.widgetWithText(TextField, '250000'), '5');
      await tester.tap(find.text('ALLOCATE BUDGET'));
      await tester.pumpAndSettle();
      expect(find.text('amountPkr must be a positive amount'), findsOneWidget);
    });

    testWidgets('a clash with an existing season offers to edit that budget', (tester) async {
      final finance = _FakeFinance()..budgetRows.add(budgetJson('b1'));
      finance.setError = const AppException(
          'A budget for Rabi 2026-27 already exists on this parcel. Edit it instead.',
          statusCode: 409, details: {'budgetId': 'b1'});
      await _pump(tester, finance, const BudgetEditorScreen());

      await tester.enterText(find.widgetWithText(TextField, '250000'), '100000');
      await tester.tap(find.text('ALLOCATE BUDGET'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('EDIT THAT BUDGET'));
      await tester.pumpAndSettle();
      expect(find.text('Edit budget'), findsOneWidget);
    });

    testWidgets('editing sends the amount and threshold only', (tester) async {
      final finance = _FakeFinance()..budgetRows.add(budgetJson('b1'));
      final app = await _pump(tester, finance, const SizedBox());
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(
            theme: buildAppTheme(),
            home: BudgetEditorScreen(budget: app.budgetById('b1'))),
      ));
      await tester.pumpAndSettle();

      // Parcel and season are fixed once money is counted against them.
      expect(find.text('PARCEL'), findsNothing);
      await tester.enterText(find.byType(TextField).first, '150000');
      await tester.enterText(find.byType(TextField).last, '90');
      await tester.tap(find.text('SAVE CHANGES'));
      await tester.pumpAndSettle();

      expect(finance.updated, (amount: 150000.0, pct: 90));
      expect(find.text('PKR 120,000'), findsOneWidget); // remaining, from the server
    });
  });

  group('vendors', () {
    testWidgets('lists, adds and removes', (tester) async {
      final finance = _FakeFinance();
      await _pump(tester, finance, const VendorsScreen());

      expect(find.text('Khan Agri Store'), findsOneWidget);
      expect(find.text('2 PURCHASES — PKR 27,000'), findsOneWidget);

      await tester.tap(find.byTooltip('Add vendor'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Khan Agri Store'), 'Chaudhry Seeds');
      await tester.enterText(find.widgetWithText(TextField, '30 days credit'), 'Cash');
      await tester.enterText(find.widgetWithText(TextField, 'Delivers to the farm gate'), 'Closed Fridays');
      await tester.tap(find.text('SAVE VENDOR'));
      await tester.pumpAndSettle();

      expect(finance.added, {'name': 'Chaudhry Seeds', 'phone': '', 'paymentTerms': 'Cash', 'notes': 'Closed Fridays'});
      expect(find.text('Chaudhry Seeds'), findsOneWidget);

      await tester.tap(find.byTooltip('Remove Khan Agri Store'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(finance.removed, 'v1');
      expect(find.text('Khan Agri Store'), findsNothing);
    });

    testWidgets('the detail shows pricing history per category', (tester) async {
      final finance = _FakeFinance();
      await _pump(tester, finance, const VendorsScreen());

      await tester.tap(find.text('Khan Agri Store'));
      await tester.pumpAndSettle();
      expect(find.text('2 purchases — average PKR 13,500, from PKR 12,000 to PKR 15,000'), findsOneWidget);
      expect(find.text('Three bags of DAP for the east block'), findsOneWidget);
    });
  });

  group('email me this report', () {
    testWidgets('sends the chosen parcel and season', (tester) async {
      final finance = _FakeFinance()..budgetRows.add(budgetJson('b1'));
      await _pump(tester, finance, const FinanceTab());

      await tester.tap(find.text('EMAIL ME THIS REPORT'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('East block').last);
      await tester.tap(find.text('Rabi 2026-27'));
      await tester.tap(find.text('SEND REPORT'));
      await tester.pumpAndSettle();

      expect(finance.emailed, (parcelId: 'p1', season: 'Rabi 2026-27', format: 'csv'));
      expect(find.text('Report with 4 expenses sent to owner@example.test'), findsOneWidget);
    });

    testWidgets('can ask for a PDF instead', (tester) async {
      final finance = _FakeFinance();
      await _pump(tester, finance, const FinanceTab());

      await tester.tap(find.text('EMAIL ME THIS REPORT'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('PDF'));
      await tester.tap(find.text('SEND REPORT'));
      await tester.pumpAndSettle();

      expect(finance.emailed, (parcelId: null, season: null, format: 'pdf'));
    });

    testWidgets('shows the server’s refusal', (tester) async {
      final finance = _FakeFinance()
        ..emailError = const AppException('Verify your email address before reports can be sent to it',
            statusCode: 422);
      await _pump(tester, finance, const FinanceTab());

      await tester.tap(find.text('EMAIL ME THIS REPORT'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SEND REPORT'));
      await tester.pumpAndSettle();
      expect(find.text('Verify your email address before reports can be sent to it'), findsOneWidget);
    });
  });
}
