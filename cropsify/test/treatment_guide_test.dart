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

  test('every disease class carries diagnosis and prevention, and PPE where it sprays', () async {
    final treatments = (jsonDecode(await rootBundle.loadString('assets/ml/treatments.json'))
        as Map<String, dynamic>)['treatments'] as Map<String, dynamic>;
    for (final label in treatments.keys) {
      final t = (await TreatmentGuide().forLabel(label))!;
      expect(t.hasDiagnosis, isTrue, reason: label);
      expect(t.prevention, isNotEmpty, reason: label);
      if (t.hasSafety) expect(t.ppe, isNotNull, reason: label);
    }
  });

  test('no label figure ships without the source it was read from', () async {
    final treatments = (jsonDecode(await rootBundle.loadString('assets/ml/treatments.json'))
        as Map<String, dynamic>)['treatments'] as Map<String, dynamic>;
    for (final entry in treatments.entries) {
      final j = entry.value as Map<String, dynamic>;
      if (j['dose'] != null) {
        expect(Treatment.doseUnits.containsKey(j['dose_unit']), isTrue, reason: entry.key);
      }
      if (j['dose_source_url'] == null) {
        expect(j['dose'], isNull, reason: entry.key);
        expect(j['phi_days'], isNull, reason: entry.key);
        expect(j['reentry_hours'], isNull, reason: entry.key);
      }
    }
  });

  test('an unsourced dose in a hand-edited asset is refused; the step says follow the label', () {
    final t = Treatment.fromJson({
      'record_id': 'X1', 'source_crop': 'Wheat', 'standard_name': 'Rust',
      'chemical': 'Propiconazole', 'chemical_safety': true,
      'dose': '999 ml/acre', 'dose_unit': 'acre', 'phi_days': 1, 'reentry_hours': 1,
    }, 'Use only products registered in Pakistan.');

    expect(t.dose, isNull);
    expect(t.phiDays, isNull);
    expect(t.reentryHours, isNull);
    final chem = t.steps.firstWhere((s) => s.title.startsWith('Chemical'));
    expect(chem.points.first, startsWith('Dose: follow the product label'));
  });

  test('a sourced dose is shown with where it came from', () {
    final t = Treatment.fromJson({
      'record_id': 'X2', 'source_crop': 'Wheat', 'standard_name': 'Rust',
      'chemical': 'Propiconazole', 'chemical_safety': true,
      'dose': 'Propiconazole 25 EC: 200 ml/acre', 'dose_unit': 'acre', 'phi_days': 30,
      'dose_source_url': 'https://www.example.gov.pk/schedule.pdf',
    }, '');
    expect(t.doseLine, 'Dose: Propiconazole 25 EC: 200 ml/acre (example.gov.pk).');
    expect(t.phiDays, 30);
  });

  test('a dose that is not per acre says so', () {
    final t = Treatment.fromJson({
      'record_id': 'X3', 'source_crop': 'Tomato', 'standard_name': 'Early blight',
      'chemical': 'Mancozeb', 'chemical_safety': true,
      'dose': 'Mancozeb: 2.5 g per litre of water', 'dose_unit': 'litre_spray',
      'dose_source_url': 'https://aari.punjab.gov.pk/urdu/vegetable_faqs',
    }, '');
    expect(t.doseLine, endsWith('This is per litre of spray water, not per acre.'));
  });

  test('a dose without a known unit is refused, even with a source', () {
    final t = Treatment.fromJson({
      'record_id': 'X4', 'source_crop': 'Wheat', 'standard_name': 'Rust',
      'chemical': 'Propiconazole', 'chemical_safety': true,
      'dose': '2 ml', 'dose_unit': 'hectare', 'phi_days': 30,
      'dose_source_url': 'https://www.example.gov.pk/schedule.pdf',
    }, '');
    expect(t.dose, isNull);
    expect(t.doseLine, startsWith('Dose: follow the product label'));
    expect(t.phiDays, 30);
  });
}
