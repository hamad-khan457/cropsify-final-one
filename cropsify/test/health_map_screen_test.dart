import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/api/app_exception.dart';
import 'package:cropsify/data/models/manager_model.dart';
import 'package:cropsify/data/models/satellite_model.dart';
import 'package:cropsify/data/repositories/satellite_repository.dart';
import 'package:cropsify/screens/health_map_screen.dart';
import 'package:cropsify/screens/satellite_fullscreen_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';
import 'package:cropsify/widgets/satellite_field_map.dart';

import 'satellite_fixture.dart';

/// Serves fixed payloads, or throws, in place of the API.
class _FakeSatellite extends SatelliteRepository {
  final Map<String, dynamic>? payload;
  final AppException? failure;
  _FakeSatellite({this.payload, this.failure});

  @override
  Future<SatelliteHealth> health(String parcelId, {bool pixels = true}) async {
    if (failure != null) throw failure!;
    return SatelliteHealth.fromJson(payload!);
  }

  @override
  Future<List<SatelliteScene>> history(String parcelId, {int limit = 26}) async {
    if (failure != null) throw failure!;
    return [
      SatelliteScene.fromJson({'id': 'a', 'acquired_on': '2026-10-06', 'status': 'usable',
                               'cloud_pct': 0, 'pixel_size_m': 10, 'pixel_count': 3, 'ndvi_mean': 0.07}),
      SatelliteScene.fromJson({'id': 'b', 'acquired_on': '2026-10-01', 'status': 'cloudy',
                               'cloud_pct': 88, 'pixel_size_m': 10, 'pixel_count': 0, 'ndvi_mean': null}),
    ];
  }
}

Future<void> _pump(WidgetTester tester, SatelliteRepository repo, {String? parcelId = 'p1'}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider(
      create: (_) => AppState(satellite: repo),
      child: MaterialApp(theme: buildAppTheme(), home: HealthMapScreen(parcelId: parcelId)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  // No network in a widget test: draw the measured pixels without the photo.
  setUpAll(() => SatelliteFieldMap.loadImagery = false);

  testWidgets('reads as an article: headline, what changed, what to do, short zone card', (tester) async {
    await _pump(tester, _FakeSatellite(payload: healthJson()));

    expect(find.textContaining('SENTINEL-2 · 2026-10-06'), findsOneWidget);
    // Only one clear pass in the history, so there is nothing to compare yet.
    expect(find.text('A first clear look at this field, with one patch to check.'), findsOneWidget);
    expect(find.textContaining('Average greenness (NDVI) was 0.07'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('No earlier clear pass to compare with yet.'), 200);
    await tester.scrollUntilVisible(find.text('Check that irrigation reaches zone 1.'), 200);
    await tester.scrollUntilVisible(find.text('Latest pass'), 200);

    await tester.scrollUntilVisible(find.text('Zone 1'), 200);
    expect(find.text('CRITICAL'), findsOneWidget);
    expect(find.text('Greenness down 83% since 29 Sep'), findsOneWidget);
    expect(find.text('Likely water stress'), findsOneWidget);
    expect(find.text('INVESTIGATION TASK · PENDING · BILAL'), findsOneWidget);
    expect(find.text('OPEN IN MAPS'), findsNothing);
    // The measurement detail is one tap away, not on the card.
    expect(find.textContaining('Confirmed: NDVI'), findsNothing);
    await tester.tap(find.text('DETAILS'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Confirmed: NDVI'), findsOneWidget);

    // The limitations are folded away at the end.
    await tester.scrollUntilVisible(find.text('About this map'), 200);
    expect(find.textContaining('half an acre'), findsNothing);
    await tester.tap(find.text('About this map'));
    await tester.pumpAndSettle();
    expect(find.textContaining('half an acre'), findsOneWidget);
  });

  testWidgets('the map is drawn over the photo layer and opens full screen on tap', (tester) async {
    await _pump(tester, _FakeSatellite(payload: healthJson()));
    expect(find.byType(SatelliteFieldMap), findsOneWidget);
    expect(find.text('FULL SCREEN'), findsOneWidget);

    await tester.tap(find.byType(SatelliteFieldMap));
    await tester.pumpAndSettle();
    expect(find.byType(SatelliteFullscreenScreen), findsOneWidget);
    expect(find.textContaining('SENTINEL-2 · 2026-10-06'), findsWidgets);
    expect(find.textContaining('different date'), findsOneWidget);

    await tester.tap(find.text('MOISTURE · NDMI'));
    await tester.pumpAndSettle();
    expect(find.text('MOIST'), findsOneWidget);
  });

  testWidgets('switching to moisture keeps the map and changes the legend', (tester) async {
    await _pump(tester, _FakeSatellite(payload: healthJson()));
    await tester.tap(find.text('MOISTURE · NDMI'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.textContaining('water-stress signature'), 100);
    expect(find.textContaining('water-stress signature'), findsOneWidget);
  });

  testWidgets('before the first pass it explains why, and draws no map', (tester) async {
    await _pump(tester, _FakeSatellite(payload: {
      'parcelId': 'p1', 'hasData': false, 'monitoring': null, 'scene': null,
      'latest_pass': null, 'age_days': null, 'stale': false, 'zones': <dynamic>[],
      'thresholds': {'stressed_below': 0.4, 'healthy_from': 0.6},
      'limitations': ['Satellite monitoring starts on the next scheduled run — no data yet.'],
    }));
    expect(find.text('NO SATELLITE MAP YET'), findsOneWidget);
    expect(find.textContaining('next scheduled run'), findsOneWidget);
    expect(find.text('VEGETATION · NDVI'), findsNothing);
    expect(find.text('Zone 1'), findsNothing);
  });

  testWidgets('an API failure is shown, not replaced by sample data', (tester) async {
    await _pump(tester, _FakeSatellite(failure: const AppException('Parcel not found', statusCode: 404)));
    expect(find.text('COULD NOT LOAD SATELLITE DATA'), findsOneWidget);
    expect(find.text('Parcel not found'), findsOneWidget);
    expect(find.text('Zone 1'), findsNothing);
  });

  testWidgets("a manager opening it without an id gets their assigned parcel, named", (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final app = AppState(satellite: _FakeSatellite(payload: healthJson()))
      ..role = 'manager'
      ..assignedParcels = const [
        AssignedParcel(parcelId: 'p1', name: 'Alipur01', permissionLevel: 'standard'),
      ];
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(theme: buildAppTheme(), home: const HealthMapScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('ALIPUR01 · SENTINEL-2 · 2026-10-06'), findsOneWidget);
    expect(find.byType(SatelliteFieldMap), findsOneWidget);
  });

  testWidgets('signed out with no parcel, it says so instead of inventing a field', (tester) async {
    await _pump(tester, _FakeSatellite(payload: healthJson()), parcelId: null);
    expect(find.text('NO PARCEL TO SHOW'), findsOneWidget);
    expect(find.text('VEGETATION · NDVI'), findsNothing);
  });
}
