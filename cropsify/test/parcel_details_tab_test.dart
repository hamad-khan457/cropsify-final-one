import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/api/app_exception.dart';
import 'package:cropsify/data/models/auth_user.dart';
import 'package:cropsify/data/models/farm_models.dart';
import 'package:cropsify/data/models/manager_model.dart';
import 'package:cropsify/data/models/parcel_model.dart';
import 'package:cropsify/data/models/satellite_model.dart';
import 'package:cropsify/data/repositories/farm_repository.dart';
import 'package:cropsify/data/repositories/manager_repository.dart';
import 'package:cropsify/data/repositories/parcel_repository.dart';
import 'package:cropsify/data/repositories/satellite_repository.dart';
import 'package:cropsify/screens/parcel_detail_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';

// No boundary: the preview would fetch satellite tiles, which a test cannot.
const _parcel = ParcelModel(
  id: 'p1', name: 'Lane 2', location: 'Okara', areaAcres: 6.2,
  soilType: 'sandy', phLevel: 7.4, irrigation: 'tubewell',
);

class _FakeParcels extends ParcelRepository {
  @override
  Future<ParcelModel> getById(String id) async => _parcel;
  @override
  Future<List<ParcelModel>> getMyParcels() async => [_parcel];
}

class _FakeManagers extends ManagerRepository {
  @override
  Future<List<ManagerModel>> assignmentsFor(String parcelId) async => const [];

  /// The directory the Managers screen lists.
  @override
  Future<List<ManagerModel>> search({
    String? query,
    String? location,
    String? crop,
    double? minRating,
    int limit = 20,
    int offset = 0,
  }) async =>
      offset == 0 ? const [ManagerModel(id: 'm1', fullName: 'Ghina Ijaz')] : const [];
}

class _FakeSatellite extends SatelliteRepository {
  @override
  Future<SatelliteHealth> health(String parcelId, {bool pixels = true}) async =>
      throw const AppException('No pass yet');
}

class _FakeFarm extends FarmRepository {
  final bool started;
  final replanned = <String>[];
  _FakeFarm({required this.started});

  @override
  Future<List<SeasonalPlan>> plans({String? parcelId, String? status}) async => [
        if (replanned.isEmpty)
          SeasonalPlan.fromJson({
            'id': 'pl1', 'parcel_id': 'p1', 'crop_id': 'wheat', 'crop_name': 'Wheat',
            'sowing_date': '2026-11-01', 'harvest_date': '2027-04-01',
            'status': 'active', 'season_started': started,
          }),
      ];

  @override
  Future<int> replanPlan(String id) async {
    replanned.add(id);
    return 2;
  }

  @override
  Future<List<PlanActivity>> calendar({String? parcelId, String? from, String? to}) async =>
      const [];
}

Future<void> _openDetails(WidgetTester tester, _FakeFarm farm, {String tab = 'DETAILS'}) async {
  // Wider than a phone: the test font draws every glyph a full em wide, which
  // overflows headings and button labels that fit on a device.
  tester.view.physicalSize = const Size(640, 2200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final app = AppState(
      parcels: _FakeParcels(), managers: _FakeManagers(),
      satellite: _FakeSatellite(), farm: farm)
    ..user = const AuthUser(id: 'u1', fullName: 'Owner', email: 'o@x.test', role: 'landowner');
  // As in the app: a parcel is opened from the parcel list, so it is loaded.
  await app.loadParcels();
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: app,
    child: MaterialApp(
      theme: buildAppTheme(),
      home: ParcelDetailScreen(parcel: _parcel.toParcel()),
    ),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.text(tab));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the tabs are overview, manager, health and details', (tester) async {
    await _openDetails(tester, _FakeFarm(started: false));
    final labels = ['OVERVIEW', 'MANAGER', 'HEALTH', 'DETAILS'];
    final xs = [for (final l in labels) tester.getTopLeft(find.text(l)).dx];
    expect(xs, orderedEquals([...xs]..sort()));
    expect(find.text('HISTORY'), findsNothing);
  });

  testWidgets('shows what was registered, with a way to correct each part', (tester) async {
    await _openDetails(tester, _FakeFarm(started: false));
    expect(find.text('Sandy'), findsOneWidget);
    expect(find.text('7.4'), findsOneWidget);
    expect(find.text('Tube-well'), findsOneWidget);
    expect(find.text('DRAW BOUNDARY'), findsOneWidget);
    expect(find.text('EDIT DETAILS'), findsOneWidget);
  });

  testWidgets('before sowing, the crop plan can be changed', (tester) async {
    final farm = _FakeFarm(started: false);
    await _openDetails(tester, farm);

    await tester.tap(find.text('CHANGE CROP PLAN'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change crop'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(farm.replanned, ['pl1']);
  });

  testWidgets('once sowing has started, it cannot', (tester) async {
    await _openDetails(tester, _FakeFarm(started: true));
    expect(find.text('CHANGE CROP PLAN'), findsNothing);
    expect(find.textContaining('can no longer be changed'), findsOneWidget);
  });

  testWidgets('a parcel with no manager offers to hire one from the managers list',
      (tester) async {
    await _openDetails(tester, _FakeFarm(started: false), tab: 'MANAGER');

    await tester.tap(find.text('HIRE A MANAGER'));
    await tester.pumpAndSettle();

    expect(find.text('Managers'), findsOneWidget);
    expect(find.text('Ghina Ijaz'), findsOneWidget);
  });
}
