import 'package:cropsify/data/sample_data.dart';
import 'package:cropsify/manager_theme.dart';
import 'package:cropsify/screens/crop_plan_screen.dart';
import 'package:cropsify/screens/parcel_detail_screen.dart';
import 'package:cropsify/screens/seasonal_calendar_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// Parcel detail (every section), the AI crop plan and the season calendar fit
/// a small phone at normal and large text. Signed out, so each draws from its
/// sample data and nothing reaches a network.
void main() {
  final parcel = SampleData.parcels.first;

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
    for (final tab in ['Overview', 'Manager', 'Health', 'Details']) {
      testWidgets('parcel detail, $tab, fits at text x$scale', (tester) async {
        await pump(tester, ParcelDetailScreen(parcel: parcel), scale);
        await tester.tap(find.text(tab));
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('crop plan fits at text x$scale', (tester) async {
      await pump(tester, CropPlanScreen(parcel: parcel), scale);
      expect(find.text('AI crop plan'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('season calendar fits at text x$scale', (tester) async {
      await pump(tester, SeasonalCalendarScreen(crop: parcel.crop, parcel: parcel), scale);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }
}
