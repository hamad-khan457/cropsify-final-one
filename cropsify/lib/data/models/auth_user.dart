/// The signed-in account, as returned by /auth/login, /auth/verify-otp and
/// /users/me. Field names are snake_case on the wire (Postgres columns) with
/// camelCase fallbacks, since a couple of endpoints reshape their payload.
class AuthUser {
  final String id;
  final String fullName;
  final String email;
  final String? phone;
  final String? cnic;

  /// Always lowercase: landowner | manager | worker | admin.
  final String role;

  final bool isVerified;
  final bool isActive;

  /// Free text the user writes about their education or experience. Null when unset.
  final String? qualification;

  /// The attachment holding the profile picture, or null for initials.
  final String? photoId;

  /// `en` or `ur` as last chosen, or null when never chosen — the app then
  /// uses the role's default (Urdu for a worker, FR1.34).
  final String? lang;

  const AuthUser({
    required this.id,
    required this.fullName,
    required this.email,
    this.phone,
    this.cnic,
    required this.role,
    this.isVerified = false,
    this.isActive = true,
    this.qualification,
    this.photoId,
    this.lang,
  });

  factory AuthUser.fromJson(Map<String, dynamic> j) => AuthUser(
        id: j['id'] as String,
        fullName: (j['full_name'] ?? j['fullName'] ?? '') as String,
        email: (j['email'] ?? '') as String,
        phone: j['phone'] as String?,
        cnic: j['cnic'] as String?,
        role: ((j['role'] ?? 'landowner') as String).toLowerCase(),
        isVerified: (j['is_verified'] ?? j['isVerified'] ?? false) as bool,
        isActive: (j['is_active'] ?? j['isActive'] ?? true) as bool,
        qualification: (j['qualification'] as String?)?.trim().isEmpty ?? true ? null : j['qualification'] as String,
        photoId: (j['photo_id'] ?? j['photoId']) as String?,
        lang: switch (j['lang']) { 'en' => 'en', 'ur' => 'ur', _ => null },
      );

  /// First name only — the shells greet the user by it.
  String get shortName => fullName.trim().split(RegExp(r'\s+')).first;

  String get roleLabel => switch (role) {
        'landowner' => 'Landowner',
        'manager' => 'Farm Manager',
        'worker' => 'Field Worker',
        'admin' => 'Administrator',
        _ => role,
      };
}

/// What a successful sign-in hands back: the account plus its token pair.
class AuthSession {
  final AuthUser user;
  final String accessToken;
  final String refreshToken;

  const AuthSession({
    required this.user,
    required this.accessToken,
    required this.refreshToken,
  });

  factory AuthSession.fromJson(Map<String, dynamic> data) => AuthSession(
        user: AuthUser.fromJson(data['user'] as Map<String, dynamic>),
        accessToken: data['accessToken'] as String,
        refreshToken: data['refreshToken'] as String,
      );
}
