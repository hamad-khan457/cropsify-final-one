import 'package:cropsify/data/device/device_label.dart';
import 'package:cropsify/data/models/device_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DeviceSession', () {
    test('reads a row from GET /auth/sessions', () {
      final s = DeviceSession.fromJson({
        'id': 's1',
        'deviceName': 'Samsung Galaxy A51 · Android 13',
        'location': 'Islamabad, Pakistan',
        'startedAt': '2026-10-12T03:04:00.000Z',
        'lastActiveAt': '2026-10-13T08:00:00.000Z',
        'current': true,
      });
      expect(s.model, 'Samsung Galaxy A51');
      expect(s.system, 'Android 13');
      expect(s.location, 'Islamabad, Pakistan');
      expect(s.current, isTrue);
      expect(s.isIphone, isFalse);
      expect(s.startedAt!.isUtc, isFalse); // shown in the phone's time
    });

    test('an unknown place is null, not an empty string', () {
      final s = DeviceSession.fromJson({'id': 's2', 'deviceName': 'iPhone 13 · iOS 17.2', 'location': ''});
      expect(s.location, isNull);
      expect(s.isIphone, isTrue);
    });
  });

  group('DeviceLabel.androidName', () {
    test('maker and model when the phone has no readable name', () {
      expect(DeviceLabel.androidName(manufacturer: 'samsung', model: 'SM-A515F', name: 'SM-A515F'),
          'Samsung SM-A515F');
    });

    test('the phone\'s own name, with the maker added once', () {
      expect(DeviceLabel.androidName(manufacturer: 'samsung', model: 'SM-A515F', name: 'Galaxy A51'),
          'Samsung Galaxy A51');
      expect(DeviceLabel.androidName(manufacturer: 'Google', model: 'Pixel 7', name: 'Google Pixel 7'),
          'Google Pixel 7');
      expect(DeviceLabel.androidName(manufacturer: 'Xiaomi', model: 'Redmi Note 12'),
          'Xiaomi Redmi Note 12');
    });
  });
}
