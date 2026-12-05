import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cropsify/manager_theme.dart';
import 'package:cropsify/widgets/manager_ui.dart';

/// The New subtask dialog's worker chip: a long name, or the placeholder, at
/// large text on a small phone ends in "…" — it once overflowed the dialog by
/// 12 px with yellow and black stripes.
void main() {
  testWidgets('a shrinking chip fits a dialog on a 360 dp phone at text x1.3', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(MaterialApp(
      theme: buildManagerTheme(),
      home: Scaffold(
        body: AlertDialog(
          title: const Text('New subtask'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const MFieldLabel('Give to worker (optional)'),
              MChoiceChip(
                  label: 'Muhammad Abdul Rehman Qureshi', selected: true,
                  icon: Icons.person_add_alt_outlined, onTap: () {}, shrinkLabel: true),
              MChoiceChip(
                  label: 'Choose a worker', selected: false,
                  icon: Icons.person_add_alt_outlined, onTap: () {}, shrinkLabel: true),
            ]),
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('Muhammad Abdul Rehman Qureshi'), findsOneWidget);
  });
}
