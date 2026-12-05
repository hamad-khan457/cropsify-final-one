import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/models/farm_models.dart';
import 'package:cropsify/data/models/parcel_model.dart';
import 'package:cropsify/data/repositories/parcel_repository.dart';
import 'package:cropsify/screens/add_parcel_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';

/// Records the PATCH the edit screen sends, and answers as the server would.
class _FakeParcels extends ParcelRepository {
  Map<String, Object?>? sent;

  @override
  Future<ParcelModel> updateParcel(
    String id, {
    String? name,
    String? location,
    String? soilType,
    String? irrigation,
    ({double? ph, ({double n, double p, double k})? npk})? soil,
    List<LatLng>? coordinates,
  }) async {
    sent = {
      'name': name, 'location': location, 'soilType': soilType, 'irrigation': irrigation,
      'ph': soil?.ph, 'npk': soil?.npk, 'coordinates': coordinates,
    };
    return ParcelModel(id: id, name: name ?? _stored.name, soilType: soilType, phLevel: soil?.ph);
  }
}

const _stored = ParcelModel(
  id: 'p1',
  name: 'Lane 2',
  location: 'Okara',
  areaAcres: 6.2,
  soilType: 'clay',
  phLevel: 8.9,
  nitrogen: 120,
  phosphorus: 60,
  potassium: 60,
  irrigation: 'canal',
);

void main() {
  test('a plan waiting for its manager still holds the parcel', () {
    final plan = SeasonalPlan.fromJson({
      'id': 'pl1', 'parcel_id': 'p1', 'crop_id': 'wheat', 'crop_name': 'Wheat',
      'sowing_date': '2026-11-01', 'harvest_date': '2027-04-01',
      'status': 'awaiting_manager', 'season_started': false,
    });
    expect(plan.isLive, isTrue);
    expect(plan.seasonStarted, isFalse);
    expect(SeasonalPlan.fromJson({'status': 'abandoned'}).isLive, isFalse);
  });

  test('irrigation reads back as the label it was chosen by', () {
    expect(ParcelModel.irrigationLabel('tubewell'), 'Tube-well');
    expect(ParcelModel.irrigationLabel('other'), 'Other');
    expect(ParcelModel.irrigationLabel(null), '—');
  });

  testWidgets('editing details starts from what is stored and saves the correction',
      (tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final parcels = _FakeParcels();
    ParcelModel? popped;
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => AppState(parcels: parcels),
      child: MaterialApp(
        theme: buildAppTheme(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              popped = await Navigator.of(context).push<ParcelModel>(MaterialPageRoute(
                  builder: (_) => const AddParcelScreen(
                      editing: _stored, section: ParcelEditSection.details)));
            },
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Edit details'), findsOneWidget);
    TextField field(String text) => tester.widget<TextField>(find.byWidgetPredicate(
        (w) => w is TextField && w.controller?.text == text));
    // What was registered, ready to correct — including a soil the add flow
    // does not offer.
    expect(field('Lane 2'), isNotNull);
    expect(field('8.9'), isNotNull);
    expect(field('120-60-60'), isNotNull);
    expect(find.text('Clay'), findsOneWidget);

    await tester.tap(find.text('Sandy'));
    await tester.enterText(find.byWidgetPredicate(
        (w) => w is TextField && w.controller?.text == '8.9'), '7.4');
    await tester.enterText(find.byWidgetPredicate(
        (w) => w is TextField && w.controller?.text == '120-60-60'), '');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    expect(parcels.sent!['soilType'], 'sandy');
    expect(parcels.sent!['ph'], 7.4);
    // An emptied NPK is sent as cleared, not left as it was.
    expect(parcels.sent!['npk'], isNull);
    // A details edit never touches the boundary.
    expect(parcels.sent!['coordinates'], isNull);
    expect(popped?.phLevel, 7.4);
  });

  testWidgets('an impossible pH is caught before anything is sent', (tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final parcels = _FakeParcels();
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => AppState(parcels: parcels),
      child: MaterialApp(
        theme: buildAppTheme(),
        home: const AddParcelScreen(editing: _stored, section: ParcelEditSection.details),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.enterText(find.byWidgetPredicate(
        (w) => w is TextField && w.controller?.text == '8.9'), '15');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    expect(find.text('pH must be between 0 and 14'), findsOneWidget);
    expect(parcels.sent, isNull);
  });
}
