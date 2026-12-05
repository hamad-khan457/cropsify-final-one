import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/manager_theme.dart';
import 'package:cropsify/screens/manager_shell.dart';
import 'package:cropsify/state/app_state.dart';

/// Every manager tab lays out on a small phone with enlarged text — no yellow
/// and black overflow stripes, nothing pushed off its card. A label that wraps
/// (as "Workers present" does at large text) must grow its card, not spill.
void main() {
  // 1.15 and 1.2 too: the Today tab's pills and a Ledger amount overflowed there, not at 1.0 or 1.3.
  for (final scale in [1.0, 1.15, 1.2, 1.3]) {
    testWidgets('all five manager tabs fit at 360 dp wide, text x$scale', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final app = AppState()..role = 'manager';
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(theme: buildManagerTheme(), home: const ManagerShell()),
      ));
      await tester.pump();

      for (var tab = 0; tab < 5; tab++) {
        app.setManagerTab(tab);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull, reason: 'tab $tab overflowed or threw');
      }
    });
  }
}
