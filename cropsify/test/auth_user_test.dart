import 'package:cropsify/data/models/auth_user.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const base = {
    'id': 'u1',
    'full_name': 'Ayesha Malik',
    'email': 'ayesha@example.pk',
    'role': 'landowner',
    'is_verified': true,
  };

  test('reads the qualification and the profile photo from /users/me', () {
    final u = AuthUser.fromJson({...base, 'qualification': 'BSc Agriculture', 'photo_id': 'a1'});
    expect(u.qualification, 'BSc Agriculture');
    expect(u.photoId, 'a1');
  });

  test('an unset or blank qualification is null, so the profile shows nothing', () {
    expect(AuthUser.fromJson(base).qualification, isNull);
    expect(AuthUser.fromJson({...base, 'qualification': '  '}).qualification, isNull);
    expect(AuthUser.fromJson({...base, 'qualification': null}).photoId, isNull);
  });

  test('login payloads without the new fields still parse', () {
    final u = AuthUser.fromJson({'id': 'u2', 'fullName': 'Bilal Khan', 'email': 'b@x.pk', 'role': 'MANAGER'});
    expect(u.role, 'manager');
    expect(u.qualification, isNull);
    expect(u.photoId, isNull);
  });
}
