import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/api/app_exception.dart';
import 'package:cropsify/data/models/manager_model.dart';
import 'package:cropsify/data/models/satellite_model.dart';
import 'package:cropsify/data/repositories/satellite_repository.dart';
import 'package:cropsify/screens/satellite_fullscreen_screen.dart';
import 'package:cropsify/screens/tabs/manager_field_tab.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';
import 'package:cropsify/widgets/satellite_field_map.dart';

import 'satellite_fixture.dart';

/// Serves a fixed payload, or throws, and records which parcels were asked for.
class _FakeSatellite extends SatelliteRepository {
  final Map<String, dynamic>? payload;
  final AppException? failure;
  final asked = <String>[];
  _FakeSatellite({this.payload, this.failure});

  @override
  Future<SatelliteHealth> health(String parcelId, {bool pixels = true}) async {
    asked.add(parcelId);
    if (failure != null) throw failure!;
    return SatelliteHealth.fromJson({...payload!, 'parcelId': parcelId});
  }
}

const _alipur = AssignedParcel(
  parcelId: 'p1',
  name: 'Alipur01',
  permissionLevel: 'standard',
  coordinates: [LatLng(31.42, 73.08), LatLng(31.421, 73.08), LatLng(31.421, 73.081)],
);

Future<void> _pump(WidgetTester tester, _FakeSatellite repo,
    {List<AssignedParcel> parcels = const [_alipur]}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final app = AppState(satellite: repo)
    ..role = 'manager'
    ..assignedParcels = parcels;
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(theme: buildAppTheme(), home: const Scaffold(body: ManagerFieldTab())),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  // No network in a widget test: draw the measured pixels without the photo.
  setUpAll(() => SatelliteFieldMap.loadImagery = false);

  testWidgets('draws the latest pass and its measured figures, not the placeholder', (tester) async {
    final repo = _FakeSatellite(payload: healthJson());
    await _pump(tester, repo);

    expect(repo.asked, ['p1']);
    expect(find.byType(SatelliteFieldMap), findsOneWidget);
    expect(find.text('SATELLITE NDVI — 2026-10-06 · 1 DAY AGO'), findsOneWidget);
    expect(find.text('0.07'), findsOneWidget);  // mean NDVI
    expect(find.text('-0.09'), findsOneWidget); // mean NDMI
    expect(find.textContaining('1 stressed zone flagged'), findsOneWidget);
    expect(find.textContaining('not connected yet'), findsNothing);

    await tester.tap(find.byType(SatelliteFieldMap));
    await tester.pumpAndSettle();
    expect(find.byType(SatelliteFullscreenScreen), findsOneWidget);
  });

  testWidgets("before the first pass it gives the server's reason and draws no map", (tester) async {
    await _pump(tester, _FakeSatellite(payload: {
      'parcelId': 'p1', 'hasData': false, 'monitoring': null, 'scene': null,
      'latest_pass': null, 'age_days': null, 'stale': false, 'zones': <dynamic>[],
      'thresholds': {'stressed_below': 0.4, 'healthy_from': 0.6},
      'limitations': ["Draw this parcel's boundary to start satellite monitoring."],
    }));
    expect(find.byType(SatelliteFieldMap), findsNothing);
    expect(find.text('ALIPUR01 · NO MAP YET'), findsOneWidget);
    expect(find.textContaining('Draw this parcel'), findsOneWidget);
    expect(find.text('—'), findsNWidgets(2));
  });

  testWidgets("the landowner's plan not covering satellite is said plainly", (tester) async {
    await _pump(tester, _FakeSatellite(
        failure: const AppException('Satellite monitoring is a Pro feature', statusCode: 402, code: 'PLAN_LIMIT')));
    expect(find.textContaining('plan does not include satellite monitoring'), findsOneWidget);
    expect(find.byType(SatelliteFieldMap), findsNothing);
  });

  testWidgets('with no parcel assigned it asks for nothing and says so', (tester) async {
    final repo = _FakeSatellite(payload: healthJson());
    await _pump(tester, repo, parcels: const []);
    expect(repo.asked, isEmpty);
    expect(find.textContaining('No parcel is assigned to you yet'), findsOneWidget);
    expect(find.text('Crop-health map'), findsNothing);
  });

  test('an assigned parcel carries its drawn boundary from /managers/me/parcels', () {
    final p = AssignedParcel.fromJson({
      'id': 'p1', 'name': 'Alipur01', 'permission_level': 'standard',
      'coordinates': [
        {'lat': 31.42, 'lng': 73.08},
        {'lat': '31.421', 'lng': '73.08'},
        {'lat': null, 'lng': 73.0}, // malformed: dropped
      ],
    });
    expect(p.coordinates, [const LatLng(31.42, 73.08), const LatLng(31.421, 73.08)]);
    expect(AssignedParcel.fromJson({'id': 'p2', 'name': 'x'}).coordinates, isEmpty);
  });
}
