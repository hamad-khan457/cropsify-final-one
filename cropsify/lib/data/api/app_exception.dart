/// Every non-2xx response from the backend arrives as one of these.
///
/// The API answers with `{ success, message, ... }` and, on 4xx, adds a
/// machine-readable `code` plus whatever context that code implies. Screens
/// should branch on [code] rather than matching on [message] text.
class AppException implements Exception {
  final String message;
  final int? statusCode;

  /// Per-field validation failures from express-validator, e.g.
  /// `[{field: 'password', message: 'Password must contain ...'}]`.
  final List<Map<String, String>>? fieldErrors;

  /// Backend error code: INVALID_CREDENTIALS, ACCOUNT_NOT_FOUND, ACCOUNT_LOCKED,
  /// ACCOUNT_NOT_VERIFIED, ACCOUNT_DEACTIVATED, REGISTRATION_INCOMPLETE.
  final String? code;

  /// Extra fields the backend attached alongside [code] — attemptsRemaining,
  /// lockedMinutes, lockedUntil, email.
  final Map<String, dynamic> details;

  const AppException(
    this.message, {
    this.statusCode,
    this.fieldErrors,
    this.code,
    this.details = const {},
  });

  // ── Convenience reads over [details] ────────────────────────────────────────

  bool get isLocked        => code == 'ACCOUNT_LOCKED';
  bool get isDeactivated   => code == 'ACCOUNT_DEACTIVATED';

  /// Login: no account uses this email or phone (as opposed to a wrong
  /// password, which is INVALID_CREDENTIALS).
  bool get isAccountNotFound => code == 'ACCOUNT_NOT_FOUND';

  /// 402 — the Free plan is full (parcels, managers) or the feature is Pro-only.
  bool get isPlanLimit     => code == 'PLAN_LIMIT';

  /// True when the account exists but has never completed OTP verification —
  /// either a stalled sign-up or an unverified user row. The caller should send
  /// the person to the OTP screen using [email].
  bool get needsVerification =>
      code == 'REGISTRATION_INCOMPLETE' || code == 'ACCOUNT_NOT_VERIFIED';

  /// Offline / timeout — the request never reached the server.
  bool get isNetwork => statusCode == 0;

  int? get attemptsRemaining => details['attemptsRemaining'] as int?;
  int? get lockedMinutes     => details['lockedMinutes'] as int?;
  String? get email          => details['email'] as String?;

  DateTime? get lockedUntil {
    final raw = details['lockedUntil'];
    return raw is String ? DateTime.tryParse(raw) : null;
  }

  /// First validation message for [field], if the backend rejected it.
  String? errorFor(String field) {
    for (final e in fieldErrors ?? const <Map<String, String>>[]) {
      if (e['field'] == field) return e['message'];
    }
    return null;
  }

  @override
  String toString() => message;
}
