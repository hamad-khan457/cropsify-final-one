import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Access/refresh tokens and a little user metadata, held in the platform
/// keystore so a restart can restore the session without a round-trip.
///
/// Every read is wrapped: on a fresh install, or when the keystore is
/// unavailable, secure storage throws rather than returning null — and a
/// failure to read a token must look like "not signed in", never a crash.
class TokenStorage {
  TokenStorage._();

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static const _kAccess   = 'cropsify.accessToken';
  static const _kRefresh  = 'cropsify.refreshToken';
  static const _kUserId   = 'cropsify.userId';
  static const _kUserRole = 'cropsify.userRole';
  static const _kUserName = 'cropsify.userName';

  /// This install's id, sent with every sign-in. Kept through sign-out.
  static const _kDeviceId = 'cropsify.deviceId';
  static String? _deviceId;

  static Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    await Future.wait([
      _storage.write(key: _kAccess,  value: accessToken),
      _storage.write(key: _kRefresh, value: refreshToken),
    ]);
  }

  static Future<void> saveUserMeta({
    required String id,
    required String role,
    required String name,
  }) async {
    await Future.wait([
      _storage.write(key: _kUserId,   value: id),
      _storage.write(key: _kUserRole, value: role),
      _storage.write(key: _kUserName, value: name),
    ]);
  }

  static Future<String?> _read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (_) {
      return null;
    }
  }

  static Future<String?> getAccessToken()  => _read(_kAccess);
  static Future<String?> getRefreshToken() => _read(_kRefresh);
  static Future<String?> getUserId()       => _read(_kUserId);
  static Future<String?> getUserRole()     => _read(_kUserRole);
  static Future<String?> getUserName()     => _read(_kUserName);

  /// A random id made the first time it is asked for and kept for the life of
  /// the install, signed in or not. The server uses it to tell this phone
  /// signing in again from a new phone, so Security & devices lists it once.
  /// It names no person and no hardware.
  static Future<String> deviceId() async {
    final known = _deviceId ?? await _read(_kDeviceId);
    if (known != null && known.isNotEmpty) return _deviceId = known;
    final rng = Random.secure();
    final made = List.generate(16, (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    try {
      await _storage.write(key: _kDeviceId, value: made);
    } catch (_) {
      // Keystore unavailable: the id still holds for this run.
    }
    return _deviceId = made;
  }

  static Future<bool> get hasSession async =>
      (await getRefreshToken())?.isNotEmpty ?? false;

  static Future<void> clear() async {
    // Signing out is not a new phone: the install id survives the wipe.
    final id = await deviceId();
    try {
      await _storage.deleteAll();
      await _storage.write(key: _kDeviceId, value: id);
    } catch (_) {
      // Nothing to clear, or the keystore is unavailable — either way the
      // caller's intent (be signed out) still holds.
    }
  }
}
