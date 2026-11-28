import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';

/// What this phone is called in Security & devices: "Samsung Galaxy A51 ·
/// Android 13", "iPhone 13 · iOS 17.2". Sent with every sign-in.
///
/// Worked out once and kept: it does not change while the app runs.
class DeviceLabel {
  DeviceLabel._();

  static String? _cached;

  static Future<String> get() async {
    final cached = _cached;
    if (cached != null) return cached;
    String label;
    try {
      label = await _read();
    } catch (_) {
      label = _fallback();
    }
    return _cached = label;
  }

  static Future<String> _read() async {
    final info = DeviceInfoPlugin();
    if (!kIsWeb && Platform.isAndroid) {
      final a = await info.androidInfo;
      return '${androidName(manufacturer: a.manufacturer, model: a.model, name: a.name)}'
          ' · Android ${a.version.release}';
    }
    if (!kIsWeb && Platform.isIOS) {
      final i = await info.iosInfo;
      final model = i.modelName.isNotEmpty ? i.modelName : i.model;
      return '$model · iOS ${i.systemVersion}';
    }
    return _fallback();
  }

  /// "samsung" + "SM-A515F" → "Samsung SM-A515F"; the phone's own name when
  /// it has a readable one ("Galaxy A51"), prefixed with the maker if missing.
  @visibleForTesting
  static String androidName({required String manufacturer, required String model, String? name}) {
    final maker = manufacturer.isEmpty
        ? ''
        : manufacturer[0].toUpperCase() + manufacturer.substring(1).toLowerCase();
    final shown = (name ?? '').trim();
    final base = shown.isNotEmpty && shown.toLowerCase() != model.toLowerCase() ? shown : model;
    if (maker.isEmpty || base.toLowerCase().startsWith(maker.toLowerCase())) return base;
    return '$maker $base';
  }

  static String _fallback() {
    if (kIsWeb) return 'Browser';
    if (Platform.isAndroid) return 'Android phone';
    if (Platform.isIOS) return 'iPhone';
    return Platform.operatingSystem;
  }
}
