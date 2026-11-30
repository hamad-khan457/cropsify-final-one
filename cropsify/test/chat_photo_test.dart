import 'package:cropsify/data/models/scan_result_model.dart';
import 'package:cropsify/l10n/app_localizations.dart';
import 'package:cropsify/models.dart';
import 'package:cropsify/widgets/assistant_bubble.dart';
import 'package:cropsify/widgets/chat_photo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// M9 FE-1: a plant photo attached in the chat is read by the on-device model;
/// the question carries the recorded scan, and the bubble shows what was read.
void main() {
  ScanResultModel scan(double confidence, {String? openTopCrop}) => ScanResultModel(
        id: 's1',
        disease: 'Wheat Leaf Rust',
        rawLabel: 'wheat__leaf_rust',
        confidence: confidence,
        status: ScanStatus.danger,
        crop: 'wheat',
        scanTime: DateTime(2026, 11, 29),
        openTopCrop: openTopCrop,
      );

  Future<AppLocalizations> l10n(String locale) => AppLocalizations.delegate.load(Locale(locale));

  test('the label names the disease and confidence, and says when the model is unsure', () async {
    final en = await l10n('en');
    expect(ChatPhoto(path: 'p.jpg', scan: scan(88.4)).label(en), 'Wheat Leaf Rust · 88%');
    expect(ChatPhoto(path: 'p.jpg', scan: scan(41)).label(en), 'Wheat Leaf Rust · 41% (unsure)');
    final ur = await l10n('ur');
    expect(ChatPhoto(path: 'p.jpg', scan: scan(41)).label(ur), contains('غیر یقینی'));
  });

  test('a crop that narrowed the model away from the leaf is warned about', () async {
    final en = await l10n('en');
    expect(ChatPhoto(path: 'p.jpg', scan: scan(90)).cropWarning(en), isNull);
    expect(ChatPhoto(path: 'p.jpg', scan: scan(90, openTopCrop: 'rice')).cropWarning(en),
        'Left to itself the model read this as a rice disease. Check the crop.');
  });

  testWidgets('the question bubble shows the scan result above the text', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: AssistantBubble(
          maxWidth: 300,
          message: ChatMessage(me: true, text: 'What should I do?', scanLabel: 'Wheat Leaf Rust · 88%'),
        ),
      ),
    ));
    expect(find.text('Wheat Leaf Rust · 88%'), findsOneWidget);
    expect(find.text('What should I do?'), findsOneWidget);
    expect(find.byIcon(Icons.eco_outlined), findsOneWidget);
  });
}
