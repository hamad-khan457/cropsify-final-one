import 'package:cropsify/manager_theme.dart';
import 'package:cropsify/screens/add_parcel_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// The map step of Register parcel fits a small phone, at normal and large
/// text, without overflowing.
void main() {
  for (final scale in [1.0, 1.3]) {
    testWidgets('register parcel map step fits 360x640 at text x$scale', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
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
          home: const AddParcelScreen(),
        ),
      ));
      await tester.pump();

      expect(find.text('Register parcel'), findsOneWidget);
      expect(find.text('Continue'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
