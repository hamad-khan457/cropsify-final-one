import '../api/api_config.dart';
import '../api/api_service.dart';
import '../api/token_storage.dart';
import '../models/auth_user.dart';
import '../device/device_label.dart';
import '../models/device_session.dart';

/// Wraps the /auth endpoints and owns token persistence.
///
/// Payload shaping lives here so screens never have to remember backend
/// quirks — chiefly that `otpType` must be sent as `email_verification`, and
/// that the *normalised* email returned by /register is the key every
/// subsequent OTP call must use.
class AuthRepository {
  final ApiService _api;
  AuthRepository([ApiService? api]) : _api = api ?? ApiService();

  /// Sign-up OTPs are always email verification. The backend defaults to this
  /// now, but sending it explicitly keeps the client correct against older builds.
  static const _otpTypeRegistration = 'email_verification';

  /// Starts a sign-up. Returns the **normalised** email the backend stored —
  /// validators lowercase it and strip Gmail dots, so the OTP screen must use
  /// this value rather than what the user typed.
  Future<String> register({
    required String fullName,
    required String email,
    required String phone,
    required String cnic,
    required String password,
    required String role,
  }) async {
    final res = await _api.post(ApiConfig.register, {
      'fullName': fullName.trim(),
      'email': email.trim(),
      // The backend normalises these too; doing it here means the user sees a
      // validation error only when the value is genuinely wrong.
      'phone': normalizePhone(phone),
      'cnic': cnic.trim(),
      'password': password,
      'role': role.toLowerCase(),
    });
    final data = res['data'] as Map<String, dynamic>? ?? const {};
    return (data['email'] as String?) ?? email.trim().toLowerCase();
  }

  /// Verifies a sign-up OTP. On success the backend auto-logs the user in, so
  /// this returns a full session and no separate login call is needed.
  Future<AuthSession> verifyOtp({required String email, required String otp}) async {
    final res = await _api.post(ApiConfig.verifyOtp, {
      'email': email.trim(),
      'otp': otp.trim(),
      'otpType': _otpTypeRegistration,
      // Signing up signs this phone in: Security & devices lists it by name.
      'deviceName': await DeviceLabel.get(),
      'deviceId': await TokenStorage.deviceId(),
    });
    final session = AuthSession.fromJson(res['data'] as Map<String, dynamic>);
    await _persist(session);
    return session;
  }

  Future<void> resendOtp(String email) => _api.post(ApiConfig.resendOtp, {
        'email': email.trim(),
        'otpType': _otpTypeRegistration,
      });

  /// [identifier] may be an email or a phone number — the backend picks the
  /// lookup based on whether it contains '@'.
  Future<AuthSession> login({
    required String identifier,
    required String password,
  }) async {
    final id = identifier.trim();
    final res = await _api.post(ApiConfig.login, {
      'identifier': id.contains('@') ? id.toLowerCase() : normalizePhone(id),
      'password': password,
      // "Samsung Galaxy A51 · Android 13" — how Security & devices names it.
      'deviceName': await DeviceLabel.get(),
      // Signing in again on this phone replaces its old entry, not adds one.
      'deviceId': await TokenStorage.deviceId(),
    });
    final session = AuthSession.fromJson(res['data'] as Map<String, dynamic>);
    await _persist(session);
    return session;
  }

  /// Emails a single-use reset link pointing at FRONTEND_URL/reset-password.
  /// The new password is chosen on that page, so the app's job ends here.
  Future<void> forgotPassword(String email) =>
      _api.post(ApiConfig.forgotPassword, {'email': email.trim()});

  /// The same reset link, asked for while signed in: it goes to the account's
  /// own address, and this phone stays signed in once the reset is used.
  /// Returns the address it went to.
  Future<String> forgotPasswordSignedIn() async {
    final res = await _api.authPost(ApiConfig.forgotPasswordMe, const {});
    return ((res['data'] as Map<String, dynamic>)['email'] ?? '').toString();
  }

  Future<void> resetPasswordWithOtp({
    required String email,
    required String otp,
    required String newPassword,
  }) =>
      _api.post(ApiConfig.resetPasswordOtp, {
        'email': email.trim(),
        'otp': otp.trim(),
        'newPassword': newPassword,
      });

  // ── Security & devices ─────────────────────────────────────────────────────

  /// Every phone signed in to this account, this one first.
  Future<List<DeviceSession>> sessions() async {
    final res = await _api.authGet(ApiConfig.sessions);
    final list = (res['data'] as Map<String, dynamic>)['sessions'] as List? ?? const [];
    return list.map((s) => DeviceSession.fromJson(s as Map<String, dynamic>)).toList();
  }

  /// Log one other phone out. It is refused on its very next request.
  Future<void> logoutSession(String id) => _api.authDelete(ApiConfig.session(id));

  /// Log out every phone except this one. Returns how many were logged out.
  Future<int> logoutOtherSessions() async {
    final res = await _api.authPost(ApiConfig.sessionsLogoutOthers, {});
    return int.tryParse('${(res['data'] as Map<String, dynamic>)['count']}') ?? 0;
  }

  /// This phone's city, named from its GPS ("Islamabad, Pakistan").
  Future<void> reportLocation(String location) =>
      _api.authPut(ApiConfig.sessionLocation, {'location': location});

  /// Revokes the refresh token server-side, then clears local storage.
  /// Local state is cleared even if the network call fails — the user asked to
  /// be signed out, and leaving tokens behind would be worse than a stale row.
  Future<void> logout({bool allDevices = false}) async {
    final refresh = await TokenStorage.getRefreshToken();
    try {
      if (refresh != null && refresh.isNotEmpty) {
        await _api.authPost(ApiConfig.logout, {
          'refreshToken': refresh,
          'logoutAll': allDevices,
        });
      }
    } catch (_) {
      // Offline, or the token was already revoked. Fall through to the wipe.
    } finally {
      await TokenStorage.clear();
    }
  }

  /// Restores a session from the keystore on cold start. Returns null when
  /// there is nothing stored or the refresh token is no longer accepted.
  /// The stored notification preferences (FR1.9), as the server's snake_case
  /// row. Null when none were ever saved — the table's defaults then apply.
  /// The saved switches (`preferences`, null before the first save) and which
  /// channels the server can deliver on right now (`channels`: push, email,
  /// sms, phone) — so the screen can say why a switch that is on does nothing.
  Future<({Map<String, dynamic>? preferences, Map<String, dynamic> channels})>
      notificationPrefs() async {
    final res = await _api.authGet(ApiConfig.notifications);
    final data = res['data'] as Map<String, dynamic>;
    return (
      preferences: data['preferences'] as Map<String, dynamic>?,
      channels: (data['channels'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{},
    );
  }

  /// Change some preferences. Send only the fields being changed; the server
  /// keeps the rest.
  Future<Map<String, dynamic>?> updateNotificationPrefs(Map<String, dynamic> changes) async {
    final res = await _api.authPut(ApiConfig.notifications, changes);
    return (res['data'] as Map<String, dynamic>)['preferences'] as Map<String, dynamic>?;
  }

  // ── The user's own profile ──────────────────────────────────────────────────

  AuthUser _userFrom(Map<String, dynamic> res) =>
      AuthUser.fromJson((res['data'] as Map<String, dynamic>)['user'] as Map<String, dynamic>);

  /// Name and qualification. An empty qualification clears it.
  Future<AuthUser> updateProfile({required String fullName, required String qualification}) async {
    final user = _userFrom(await _api.authPatch(ApiConfig.me, {
      'fullName': fullName.trim(),
      'qualification': qualification.trim(),
    }));
    await TokenStorage.saveUserMeta(id: user.id, role: user.role, name: user.fullName);
    return user;
  }

  /// The language the app is shown in, kept on the account so it follows the
  /// user to another phone.
  Future<AuthUser> updateLang(String lang) async =>
      _userFrom(await _api.authPatch(ApiConfig.me, {'lang': lang}));

  Future<void> changePassword({required String currentPassword, required String newPassword}) =>
      _api.authPut(ApiConfig.changePassword, {
        'currentPassword': currentPassword,
        'newPassword': newPassword,
      });

  /// Upload the picture, then make it the profile photo. The server deletes
  /// the one it replaces.
  Future<AuthUser> setProfilePhoto(String filePath) async {
    final res = await _api.authPostFile(
      ApiConfig.attachments,
      filePath,
      fieldName: 'file',
      fields: {'kind': 'profile_photo'},
    );
    final id = ((res['data'] as Map<String, dynamic>)['attachment'] as Map<String, dynamic>)['id'].toString();
    return _userFrom(await _api.authPut(ApiConfig.mePhoto, {'attachmentId': id}));
  }

  Future<AuthUser> removeProfilePhoto() async => _userFrom(await _api.authDelete(ApiConfig.mePhoto));

  Future<List<int>> profilePhotoBytes(String attachmentId) =>
      _api.authGetBytes(ApiConfig.attachmentFile(attachmentId));

  /// Step one of an email change: a code goes to [newEmail]. Returns the
  /// address as the server normalised it — the one the code was sent to.
  Future<String> requestEmailChange({required String newEmail, required String password}) async {
    final res = await _api.authPost(ApiConfig.meEmail, {'newEmail': newEmail.trim(), 'password': password});
    return ((res['data'] as Map<String, dynamic>)['newEmail'] ?? newEmail.trim()).toString();
  }

  /// Step two: the code from the new inbox. The account moves on success.
  Future<AuthUser> confirmEmailChange(String otp) async =>
      _userFrom(await _api.authPost(ApiConfig.meEmailVerify, {'otp': otp.trim()}));

  Future<AuthUser?> restoreSession() async {
    if (!await TokenStorage.hasSession) return null;
    try {
      final res = await _api.authGet(ApiConfig.me);
      final data = res['data'] as Map<String, dynamic>;
      final profile = (data['profile'] ?? data['user'] ?? data) as Map<String, dynamic>;
      final user = AuthUser.fromJson(profile);
      await TokenStorage.saveUserMeta(id: user.id, role: user.role, name: user.fullName);
      return user;
    } catch (_) {
      // A dead refresh token has already been cleared by ApiService; anything
      // else (offline) simply means we cannot confirm the session right now.
      return null;
    }
  }

  Future<void> _persist(AuthSession s) async {
    await TokenStorage.saveTokens(
      accessToken: s.accessToken,
      refreshToken: s.refreshToken,
    );
    await TokenStorage.saveUserMeta(
      id: s.user.id,
      role: s.user.role,
      name: s.user.fullName,
    );
  }

  /// "0300-1234567", "0300 1234567" and "+92 300 1234567" all mean 03001234567.
  static String normalizePhone(String value) {
    var digits = value.replaceAll(RegExp(r'\D'), '');
    if (digits.startsWith('92')) digits = '0${digits.substring(2)}';
    return digits;
  }
}
