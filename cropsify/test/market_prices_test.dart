import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/api/app_exception.dart';
import 'package:cropsify/data/models/price_model.dart';
import 'package:cropsify/data/repositories/price_repository.dart';
import 'package:cropsify/screens/market_prices_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';

/// The shape GET /prices returns, trimmed to three crops: one priced from AMIS,
/// one still on the seed placeholder, one AMIS does not quote.
Map<String, dynamic> boardJson({String province = 'Punjab'}) => {
      'province': province,
      'as_of': '2026-10-14',
      'prices': [
        {
          'crop_id': 'wheat', 'crop_name': 'Wheat', 'name_ur': 'گندم', 'status': 'live',
          'price_pkr_per_40kg': 4700.0, 'input_cost_pkr_per_acre': '95000.00',
          'effective_from': '2026-10-14', 'age_days': 0, 'province': 'Punjab',
          'source': 'AMIS.pk - median fair-quality price across Punjab mandis',
          'notes': 'Median of 11 quote(s) from 11 mandi(s) on 2026-10-14 (Wheat).',
          'latest_market': {
            'price_date': '2026-10-14', 'quotes': 11, 'markets': 11,
            'median_pkr_per_40kg': 4700.0, 'low_pkr_per_40kg': 3600.0, 'high_pkr_per_40kg': 5030.0,
          },
          'amis_coverage': null,
        },
        {
          'crop_id': 'groundnut', 'crop_name': 'Groundnut / Peanut', 'status': 'placeholder',
          'price_pkr_per_40kg': 10000, 'input_cost_pkr_per_acre': 65000,
          'effective_from': '2024-10-01', 'age_days': 743, 'province': null,
          'source': 'Placeholder seed value (indicative order of magnitude, not a verified statistic)',
          'latest_market': null, 'amis_coverage': null,
        },
        {
          'crop_id': 'sugarcane', 'crop_name': 'Sugarcane', 'status': 'placeholder',
          'price_pkr_per_40kg': 425, 'input_cost_pkr_per_acre': 210000,
          'effective_from': '2024-10-01', 'age_days': 743, 'province': null,
          'source': 'Placeholder seed value', 'latest_market': null,
          'amis_coverage': 'AMIS quotes chewing cane (gandheri), not mill cane.',
        },
      ],
    };

class _FakePrices extends PriceRepository {
  final AppException? failure;
  final asked = <String?>[];
  _FakePrices({this.failure});

  @override
  Future<PriceBoard> board({String? province}) async {
    asked.add(province);
    if (failure != null) throw failure!;
    return PriceBoard.fromJson(boardJson(province: province ?? 'national'));
  }

  @override
  Future<PriceHistory> history(String cropId, {int days = 90}) async => PriceHistory.fromJson({
        'crop_id': cropId,
        'daily': [
          {'price_date': '2026-10-13', 'quotes': 9, 'median_pkr_per_40kg': 4600,
           'low_pkr_per_40kg': 3600, 'high_pkr_per_40kg': 5000},
          {'price_date': '2026-10-14', 'quotes': 11, 'median_pkr_per_40kg': 4700,
           'low_pkr_per_40kg': 3600, 'high_pkr_per_40kg': 5030},
        ],
      });

  @override
  Future<MandiQuotes> markets(String cropId) async => MandiQuotes.fromJson({
        'price_date': '2026-10-14',
        'quotes': [
          {'market_name': 'Faisalabad', 'commodity_name': 'Wheat', 'min_pkr_per_40kg': 4600,
           'max_pkr_per_40kg': 4800, 'fqp_pkr_per_40kg': 4700},
        ],
      });
}

Future<void> _pump(WidgetTester tester, PriceRepository repo) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider(
      create: (_) => AppState(prices: repo),
      child: MaterialApp(theme: buildAppTheme(), home: const MarketPricesScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('price models', () {
    test('decimal strings and unknown statuses parse safely', () {
      final board = PriceBoard.fromJson(boardJson());
      final wheat = board.prices.first;
      expect(wheat.inputCostPerAcre, 95000); // pg DECIMAL arrives as a string
      expect(wheat.status, PriceStatus.live);
      expect(wheat.latestMarket!.markets, 11);
      expect(CropPrice.fromJson({'crop_id': 'x', 'status': 'something new'}).status,
          PriceStatus.missing);
    });

    test('rupees groups thousands and drops paisa', () {
      expect(rupees(4700), 'Rs 4,700');
      expect(rupees(1234567.6), 'Rs 1,234,568');
      expect(rupees(425), 'Rs 425');
    });
  });

  testWidgets('a live price shows its mandis; a placeholder is labelled, never passed off as real',
      (tester) async {
    final repo = _FakePrices();
    await _pump(tester, repo);

    expect(repo.asked, ['Punjab']);
    expect(find.text('Rs 4,700'), findsOneWidget);
    expect(find.text('LIVE · TODAY'), findsOneWidget);
    expect(find.text('11 mandis · Rs 3,600–Rs 5,030'), findsOneWidget);
    expect(find.text('NOT A REAL PRICE'), findsNWidgets(2));
    expect(find.textContaining('profit figures for this crop are indicative only'), findsOneWidget);
    expect(find.textContaining('chewing cane'), findsOneWidget);
  });

  testWidgets('Punjab only: no province to switch to, unquoted crops listed after the live ones',
      (tester) async {
    final repo = _FakePrices();
    await _pump(tester, repo);
    expect(repo.asked, ['Punjab']);
    for (final other in ['Sindh', 'Khyber Pakhtunkhwa', 'Balochistan']) {
      expect(find.text(other), findsNothing);
    }
    expect(find.textContaining('Punjab mandis · AMIS.pk'), findsOneWidget);

    // The live price sits above the heading; the placeholders below it.
    final heading = tester.getTopLeft(find.text('Not quoted by AMIS')).dy;
    expect(tester.getTopLeft(find.text('Rs 4,700')).dy, lessThan(heading));
    for (final badge in find.text('NOT A REAL PRICE').evaluate()) {
      expect(tester.getTopLeft(find.byWidget(badge.widget)).dy, greaterThan(heading));
    }
  });

  testWidgets('tapping a crop shows the trend and each mandi', (tester) async {
    await _pump(tester, _FakePrices());
    await tester.tap(find.text('Wheat'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Median of 11 quote(s)'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Faisalabad'), 200);
    expect(find.textContaining('Rs 4,600 → Rs 4,700 (+2%)'), findsOneWidget);
  });

  testWidgets('a failed load shows the server message', (tester) async {
    await _pump(tester, _FakePrices(failure: const AppException('The crop recommendation service is unavailable.')));
    expect(find.text('The crop recommendation service is unavailable.'), findsOneWidget);
  });
}
