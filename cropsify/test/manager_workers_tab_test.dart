import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/manager_theme.dart';
import 'package:cropsify/models.dart';
import 'package:cropsify/screens/manager_shell.dart';
import 'package:cropsify/state/app_state.dart';

/// The manager's Workers tab with what a real farm starts with — one worker,
/// not yet checked in — on a small phone, at normal and enlarged text. It once
/// drew a red "GlobalKey was used multiple times" box over the Hire / Register
/// buttons.
void main() {
  Worker absent(String id, String name) => Worker(
        id: id, name: name, role: 'Field worker', initials: name.substring(0, 2).toUpperCase(),
        rating: 0, days: 0, wage: 0, present: false, checkIn: '', gps: 'Not checked in');

  for (final scale in [1.0, 1.15, 1.3]) {
    for (final count in [1, 3]) {
      testWidgets('Workers tab with $count absent worker(s) builds cleanly, text x$scale', (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 3.0; // 360 dp wide
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final app = AppState()..role = 'manager';
        app.workers
          ..clear()
          ..addAll([for (var i = 0; i < count; i++) absent('w$i', 'Worker number $i')]);
        await tester.pumpWidget(ChangeNotifierProvider.value(
          value: app,
          child: MaterialApp(theme: buildManagerTheme(), home: const ManagerShell()),
        ));
        await tester.pump();

        app.setManagerTab(2); // Today, Tasks, Workers, Ledger, Field
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        expect(find.text('Worker roster'), findsOneWidget);
        expect(find.text('Hire in your region'), findsOneWidget);
        expect(find.text('Register worker'), findsOneWidget);

        // Rebuilds (a load finishing, a check-in arriving) must not break it either.
        app.notifyListeners();
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      });
    }
  }
}
