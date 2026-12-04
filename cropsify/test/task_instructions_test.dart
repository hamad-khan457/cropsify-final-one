import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cropsify/theme.dart';
import 'package:cropsify/widgets/maps_link.dart';
import 'package:cropsify/widgets/task_instructions.dart';

/// Task instructions on the landowner's task screen: short first, and the
/// server's long Google Maps link replaced by a small button.

const _maps = 'https://www.google.com/maps/dir/?api=1&destination=33.684210,73.047950';
const _satelliteText = 'The satellite pass on 2026-11-28 found a high stressed patch.\n'
    'Area: 0.42 ha · NDVI 0.31 (rest of parcel 0.55)\n'
    'Likely cause: water stress on the low corner\n'
    'Location: 33.684210, 73.047950 — $_maps\n'
    'Photograph the affected plants with Crop Scan and attach the photos to this task.';

void main() {
  test('a Maps link is taken out of the text, with the dash before it', () {
    expect(withoutMapsLink('Location: 33.684210, 73.047950 — $_maps'), 'Location: 33.684210, 73.047950');
    expect(withoutMapsLink('No link here.'), 'No link here.');
    expect(TaskInstructions.linesOf(_satelliteText).where((l) => l.contains('http')), isEmpty);
    expect(TaskInstructions.linesOf(_satelliteText), hasLength(5));
  });

  testWidgets('instructions show the first lines, without the link, until expanded', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const Scaffold(body: TaskInstructions(text: _satelliteText)),
    ));
    expect(find.textContaining('Likely cause', findRichText: true), findsOneWidget);
    expect(find.textContaining('Photograph', findRichText: true), findsNothing);

    await tester.tap(find.text('SHOW FULL INSTRUCTIONS'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Photograph', findRichText: true), findsOneWidget);
    expect(find.textContaining('Location: 33.684210, 73.047950', findRichText: true), findsOneWidget);
    expect(find.textContaining('google.com', findRichText: true), findsNothing);
  });

  testWidgets('the Maps button is small and labelled', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const Scaffold(body: Center(child: MapsChip(url: _maps))),
    ));
    expect(find.text('OPEN IN MAPS'), findsOneWidget);
    expect(tester.getSize(find.byType(MapsChip)).height, lessThan(40));
  });
}
