import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/device/speech_service.dart';
import 'package:cropsify/l10n/l10n.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';
import 'package:cropsify/widgets/listen_button.dart';

/// Read aloud (FR1.37, FR5.19) and its honest failure: a phone with no Urdu
/// voice is told how to get one — once — and is never read to in English.
class _FakeSpeech extends SpeechService {
  _FakeSpeech({required this.voices});
  final Set<String> voices;
  final spoken = <(String, String)>[];

  @override
  Future<bool> isAvailable(String locale) async => voices.contains(locale);

  @override
  Future<SpeakOutcome> speak(String text, String locale) async {
    if (!await isAvailable(locale)) return SpeakOutcome.noVoice;
    spoken.add((text, locale));
    return SpeakOutcome.spoken;
  }

  @override
  Future<void> stop() async {}
}

Future<AppState> _pump(WidgetTester tester, _FakeSpeech speech, {String lang = 'ur'}) async {
  final app = AppState(speech: speech)
    ..role = 'worker'
    ..lang = lang;
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(
        theme: buildAppTheme(),
        locale: appLocale(role: app.role, lang: app.lang),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: Center(child: ListenButton(text: () => 'دستانے پہنیں'))),
      ),
    ),
  );
  return app;
}

void main() {
  testWidgets('reads Urdu with the Urdu voice', (tester) async {
    final speech = _FakeSpeech(voices: {'ur-PK', 'en-US'});
    await _pump(tester, speech);

    await tester.tap(find.byType(ListenButton));
    await tester.pumpAndSettle();

    expect(speech.spoken, [('دستانے پہنیں', 'ur-PK')]);
    expect(find.byType(NoUrduVoiceDialog), findsNothing);
  });

  testWidgets('with no Urdu voice it explains once, in Urdu, and never uses English', (tester) async {
    final speech = _FakeSpeech(voices: {'en-US'});
    await _pump(tester, speech);

    await tester.tap(find.byType(ListenButton));
    await tester.pumpAndSettle();
    expect(find.byType(NoUrduVoiceDialog), findsOneWidget);
    expect(find.text('اس فون میں اردو آواز نہیں'), findsOneWidget);
    expect(find.text('آواز انسٹال کریں'), findsOneWidget);
    expect(speech.spoken, isEmpty, reason: 'no English voice reading Urdu');

    await tester.tap(find.text('ابھی نہیں'));
    await tester.pumpAndSettle();

    // Second tap: a short reminder, not the whole explanation again.
    await tester.tap(find.byType(ListenButton));
    await tester.pump();
    expect(find.byType(NoUrduVoiceDialog), findsNothing);
    expect(find.text('اس فون میں اردو آواز نہیں ہے'), findsOneWidget);
    expect(speech.spoken, isEmpty);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a worker in English is read to in English', (tester) async {
    final speech = _FakeSpeech(voices: {'en-US'});
    await _pump(tester, speech, lang: 'en');

    await tester.tap(find.byType(ListenButton));
    await tester.pumpAndSettle();
    expect(speech.spoken.single.$2, 'en-US');
  });
}
