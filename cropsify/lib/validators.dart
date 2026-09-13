/// Client-side form rules.
///
/// These deliberately mirror the backend's express-validator rules so the user
/// is told what is wrong before a round-trip. The server still enforces them —
/// this is a courtesy, not a security boundary.
library;

class Validators {
  Validators._();

  static final _email = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  static final _cnic = RegExp(r'^\d{5}-\d{7}-\d$');
  static final _upper = RegExp(r'[A-Z]');
  static final _digit = RegExp(r'[0-9]');

  /// Backend: min 8 chars, at least one uppercase letter and one number.
  static String? password(String value) {
    if (value.isEmpty) return 'Password is required.';
    if (value.length < 8) return 'Use at least 8 characters.';
    if (!_upper.hasMatch(value)) return 'Include at least one capital letter.';
    if (!_digit.hasMatch(value)) return 'Include at least one number.';
    return null;
  }

  static String? confirmPassword(String value, String original) {
    if (value.isEmpty) return 'Please confirm your password.';
    if (value != original) return 'Passwords do not match.';
    return null;
  }

  static String? email(String value) {
    if (value.trim().isEmpty) return 'Email is required.';
    if (!_email.hasMatch(value.trim())) return 'Enter a valid email address.';
    return null;
  }

  static String? cnic(String value) {
    if (value.trim().isEmpty) return 'CNIC is required.';
    if (!_cnic.hasMatch(value.trim())) return 'Format must be XXXXX-XXXXXXX-X.';
    return null;
  }

  /// Backend accepts 03XXXXXXXXX once punctuation is stripped.
  static String? phone(String value) {
    if (value.trim().isEmpty) return 'Phone number is required.';
    final digits = value.replaceAll(RegExp(r'\D'), '');
    final local = digits.startsWith('92') ? '0${digits.substring(2)}' : digits;
    if (!RegExp(r'^03\d{9}$').hasMatch(local)) {
      return 'Enter a valid number, e.g. 0300-1234567.';
    }
    return null;
  }
}
