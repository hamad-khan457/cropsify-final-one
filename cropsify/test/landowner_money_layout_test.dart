import 'package:cropsify/data/models/manager_model.dart';
import 'package:cropsify/manager_theme.dart';
import 'package:cropsify/models.dart';
import 'package:cropsify/screens/expense_screen.dart';
import 'package:cropsify/screens/manager_detail_screen.dart';
import 'package:cropsify/screens/manager_profile_screen.dart';
import 'package:cropsify/screens/managers_screen.dart';
import 'package:cropsify/screens/parcel_budget_screen.dart';
import 'package:cropsify/screens/tabs/finance_tab.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// The landowner's Managers and Ledger tabs, and the screens they open, fit a
/// small phone at normal and large text without overflowing. Signed out, so
/// every screen draws from its sample data and nothing reaches a network.
void main() {
  const manager = ManagerModel(id: 'm1', fullName: 'Ghina Ijaz', avgRating: 4.5, ratingCount: 2);

  Future<void> pump(WidgetTester tester, Widget home, double scale) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => AppState(),
      child: MaterialApp(
        theme: buildManagerTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: home,
      ),
    ));
    await tester.pump();
  }

  for (final scale in [1.0, 1.3]) {
    final screens = <String, Widget Function(AppState)>{
      'managers tab': (_) => const Scaffold(body: ManagersScreen(asTab: true)),
      'ledger tab': (_) => const Scaffold(body: FinanceTab()),
      'manager profile': (_) => const ManagerProfileScreen(manager: manager),
      'manager detail, payments': (_) => const ManagerDetailScreen(
          manager: manager, parcels: [(assignmentId: 'a1', parcelId: 'p1', parcelName: 'University')]),
      'manager detail, rating': (_) => const ManagerDetailScreen(
          manager: manager,
          parcels: [(assignmentId: 'a1', parcelId: 'p1', parcelName: 'University')],
          initialTab: 1),
      'expense': (app) => ExpenseScreen(expense: app.expenses.first),
      'parcel budget': (app) => ParcelBudgetScreen(
          budget: app.budgets.isNotEmpty
              ? app.budgets.first.toBudgetLine()
              : const BudgetLine(name: 'East block', spent: 30000, cap: 100000, pct: 30)),
    };
    for (final entry in screens.entries) {
      testWidgets('${entry.key} fits at text x$scale', (tester) async {
        await pump(tester, entry.value(AppState()), scale);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
