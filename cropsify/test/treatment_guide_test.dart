import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';

import 'package:cropsify/data/ml/treatment_guide.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every treatment is keyed by a label the model can output', () async {
    final labels = (jsonDecode(await rootBundle.loadString('assets/ml/label.json'))
            as Map<String, dynamic>)['classes'] as List;
    final treatments = (jsonDecode(await rootBundle.loadString('assets/ml/treatments.json'))
        as Map<String, dynamic>)['treatments'] as Map<String, dynamic>;

    expect(treatments, isNotEmpty);
    expect(labels.toSet().containsAll(treatments.keys), isTrue);
    expect(treatments.keys.where((k) => k.endsWith('__healthy')), isEmpty);
  });

  test('a crop-specific entry runs symptoms first, chemicals late, re-scan last', () async {
    final t = await TreatmentGuide().forLabel('rice__blast');

    expect(t, isNotNull);
    expect(t!.cropSpecific, isTrue);
    final titles = t.steps.map((s) => s.title).toList();
    expect(titles.first, 'Confirm the symptoms');
    expect(titles.last, 'Check the result');
    final chem = t.steps.firstWhere((s) => s.title.startsWith('Chemical'));
    expect(chem.warning, contains('registered in Pakistan'));
    // The safety line is shown once as a warning, not repeated inside the dose.
    expect(chem.body, isNot(contains('registered in Pakistan')));
    expect(titles.indexOf(chem.title), greaterThan(titles.indexOf('Field practices — start here')));
  });

  test('every disease class the model knows has crop-specific guidance', () async {
    final labels = ((jsonDecode(await rootBundle.loadString('assets/ml/label.json'))
            as Map<String, dynamic>)['classes'] as List)
        .cast<String>()
        .where((l) => !l.endsWith('__healthy'));
    for (final label in labels) {
      final t = await TreatmentGuide().forLabel(label);
      expect(t, isNotNull, reason: label);
      expect(t!.cropSpecific, isTrue, reason: label);
    }
  });

  test('a disorder with nothing to spray carries no pesticide warning', () async {
    final t = await TreatmentGuide().forLabel('sugarcane__banded_chlorosis');
    expect(t, isNotNull);
    expect(t!.steps.every((s) => s.warning == null), isTrue);
    // "Not applicable" is not shown as an action threshold.
    expect(t.steps.map((s) => s.title), isNot(contains('Decide when to act')));
  });

  test('"Not applicable — …" keeps the advice after the dash', () async {
    final t = await TreatmentGuide().forLabel('cotton__herbicide_damage');
    final when = t!.steps.firstWhere((s) => s.title == 'Decide when to act');
    expect(when.body, startsWith('Assess new growth'));
  });

  test('a healthy leaf has no treatment', () async {
    expect(await TreatmentGuide().forLabel('rice__healthy'), isNull);
  });
}
