import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cropsify/data/api/token_storage.dart';

/// The install id the server uses to list a phone once in Security & devices,
/// however often it signs in.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('is made once, kept, and survives signing out', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final first = await TokenStorage.deviceId();
    // The shape the server accepts: /^[A-Za-z0-9_-]{16,64}$/.
    expect(first, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(await TokenStorage.deviceId(), first);

    await TokenStorage.saveTokens(accessToken: 'a', refreshToken: 'r');
    await TokenStorage.clear();

    expect(await TokenStorage.getRefreshToken(), isNull);
    expect(await const FlutterSecureStorage().read(key: 'cropsify.deviceId'), first);
    expect(await TokenStorage.deviceId(), first);
  });
}
