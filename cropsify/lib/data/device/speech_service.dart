import 'package:flutter_tts/flutter_tts.dart';

/// What a "listen" tap achieved.
enum SpeakOutcome {
  spoken,

  /// The phone has no voice for that language. Never papered over by reading
  /// the text with another language's voice — an English voice spelling out
  /// Urdu is noise, and a worker would think the app is broken.
  noVoice,

  /// Text-to-speech itself failed (no engine, platform error).
  failed,
}

/// Reads text aloud through the phone's own text-to-speech voice (FR1.37,
/// FR5.19). On-device, so it works with no signal and costs no data.
///
/// Held by AppState like a repository; screens go through AppState.
class SpeechService {
  SpeechService([FlutterTts? tts]) : _ttsOverride = tts;

  final FlutterTts? _ttsOverride;
  FlutterTts? _ttsLazy;
  // Created on first use: constructing it talks to the platform channel,
  // which widget tests (and AppState() built in them) do not have.
  FlutterTts get _tts => _ttsOverride ?? (_ttsLazy ??= FlutterTts());

  /// Whether the phone can speak [locale] (`ur-PK`, `en-US`).
  Future<bool> isAvailable(String locale) async {
    try {
      final r = await _tts.isLanguageAvailable(locale);
      return r == true || r == 1;
    } catch (_) {
      return false;
    }
  }

  Future<SpeakOutcome> speak(String text, String locale) async {
    if (text.trim().isEmpty) return SpeakOutcome.spoken;
    if (!await isAvailable(locale)) return SpeakOutcome.noVoice;
    try {
      await _tts.stop();
      await _tts.setLanguage(locale);
      // A little slower than the default: these are instructions, read once.
      await _tts.setSpeechRate(0.45);
      await _tts.speak(text);
      return SpeakOutcome.spoken;
    } catch (_) {
      return SpeakOutcome.failed;
    }
  }

  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}
