import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/models/auth_user.dart';
import 'package:cropsify/data/models/worker_model.dart';
import 'package:cropsify/screens/tabs/worker_today_tab.dart';
import 'package:cropsify/l10n/l10n.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';

/// The worker's Today screen once signed in: their own name, role, parcel and
/// GPS verdict — never the demo's "Imran" and "Chak 12 North".
Future<void> _pump(WidgetTester tester, AppState app) async {
  tester.view.physicalSize = const Size(390, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(
        theme: buildAppTheme(),
        // As main.dart: Urdu, and with it right to left, only for a worker.
        locale: appLocale(role: app.role, lang: app.lang),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: WorkerTodayTab())),
    ),
  );
  await tester.pump();
}

AppState _signedInWorker() => AppState()
  ..role = 'worker'
  ..user = const AuthUser(id: 'u1', fullName: 'Abdul Rehman', email: 'a@example.test', role: 'worker');

void main() {
  testWidgets('greets the worker by name with their role and parcel', (tester) async {
    final app = _signedInWorker()
      ..myWorkerId = 'w1'
      ..myWorkerRecord = WorkerModel(
        id: 'w1',
        parcelId: 'p1',
        parcelName: 'Alipur01',
        fullName: 'Abdul Rehman',
        dailyWagePkr: 900,
        skill: 'Sprayer',
        todayCheckIn: DateTime(2026, 10, 18, 8, 5),
        todayWithinGeofence: true,
      )
      ..workerCheckedIn = true
      ..workerSince = '08:05 AM';
    await _pump(tester, app);

    expect(find.text('Assalam-o-alaikum, Abdul'), findsOneWidget);
    expect(find.text('Sprayer · Alipur01'), findsOneWidget);
    expect(find.text('On-site · Alipur01'), findsOneWidget);
    expect(find.text('Since: 08:05 AM'), findsOneWidget);
    expect(find.textContaining('Imran'), findsNothing);
    expect(find.textContaining('Chak 12'), findsNothing);
  });

  testWidgets('says plainly when no manager has registered them', (tester) async {
    final app = _signedInWorker()
      ..workerCheckedIn = false
      ..workerSince = '—';
    await _pump(tester, app);

    expect(find.text('Not on a farm yet'), findsOneWidget);
    expect(find.textContaining('No manager has added you to a farm yet'), findsOneWidget);
    expect(find.text('Not checked in'), findsOneWidget);
    expect(find.textContaining('Since'), findsNothing);
  });

  testWidgets('a check-in outside the boundary says so, without calling it a failure', (tester) async {
    final app = _signedInWorker()
      ..myWorkerId = 'w1'
      ..myWorkerRecord = const WorkerModel(
        id: 'w1',
        parcelId: 'p1',
        parcelName: 'Alipur01',
        fullName: 'Abdul Rehman',
        dailyWagePkr: 900,
        todayWithinGeofence: false,
      )
      ..workerCheckedIn = true;
    await _pump(tester, app);

    expect(find.textContaining('Outside the farm boundary'), findsOneWidget);
  });
}
