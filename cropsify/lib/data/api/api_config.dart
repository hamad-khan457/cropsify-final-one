/// Where the backend lives, and every endpoint the app talks to.
///
/// The host is chosen at build time so the same binary works on an emulator and
/// on a real handset:
///
///   flutter run                                   -> Android emulator (10.0.2.2)
///   flutter run --dart-define=BACKEND_HOST=192.168.1.20
///
/// The backend's CORS allows 192.168.*, 10.* and 172.16-31.* LAN ranges, so a
/// phone on the same Wi-Fi needs no server-side change.
library;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;

class ApiConfig {
  ApiConfig._();

  /// Supplied with --dart-define=BACKEND_HOST=<ip>. Empty when not provided.
  static const String _buildTimeHost = String.fromEnvironment('BACKEND_HOST');

  static const int port = 5000;

  /// 10.0.2.2 is how the Android emulator reaches the host machine's loopback.
  /// iOS simulators share the host's network stack, so localhost is correct there.
  static String get _host {
    if (_buildTimeHost.isNotEmpty) return _buildTimeHost;
    // dart:io is unavailable on web, so platform detection goes through
    // foundation rather than Platform.isAndroid.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return '10.0.2.2';
    }
    return 'localhost';
  }

  static String get base => 'http://$_host:$port/api/v1';

  // ── Auth ────────────────────────────────────────────────────────────────────
  static String get register          => '$base/auth/register';
  static String get verifyOtp         => '$base/auth/verify-otp';
  static String get resendOtp         => '$base/auth/resend-otp';
  static String get login             => '$base/auth/login';
  static String get refresh           => '$base/auth/refresh';
  static String get logout            => '$base/auth/logout';
  static String get forgotPassword    => '$base/auth/forgot-password';
  static String get forgotPasswordOtp => '$base/auth/forgot-password-otp';
  static String get resetPassword     => '$base/auth/reset-password';
  static String get resetPasswordOtp  => '$base/auth/reset-password-otp';

  // ── Users ───────────────────────────────────────────────────────────────────
  static String get me              => '$base/users/me';
  static String get changePassword  => '$base/users/me/password';
  static String get notifications   => '$base/users/me/notifications';

  // ── Parcels ─────────────────────────────────────────────────────────────────
  static String get parcels               => '$base/parcels';
  static String parcel(String id)         => '$base/parcels/$id';
  static String parcelHistory(String id)  => '$base/parcels/$id/history';

  // ── Scan ────────────────────────────────────────────────────────────────────
  static String get scanPredict => '$base/scan/predict';
  static String get scanHistory => '$base/scan/history';

  // ── Crop recommendations (landowners) ───────────────────────────────────────
  static String get recommendations                => '$base/recommendations';
  static String recommendationAccept(String id)    => '$base/recommendations/$id/accept';
}
