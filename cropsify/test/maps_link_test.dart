import 'package:cropsify/widgets/maps_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('findMapsLink', () {
    test('finds the link the satellite agent writes into an investigation task', () {
      const instructions = 'Walk to the stressed patch and scan the plants.\n'
          'Location: 31.420000, 73.080000 — '
          'https://www.google.com/maps/search/?api=1&query=31.420000,73.080000';
      expect(findMapsLink(instructions),
          'https://www.google.com/maps/search/?api=1&query=31.420000,73.080000');
    });

    test('finds the directions link the agent writes now (M3 FE-4)', () {
      const instructions = 'Location: 31.420000, 73.080000 — '
          'https://www.google.com/maps/dir/?api=1&destination=31.420000,73.080000\nCheck the leaves.';
      expect(findMapsLink(instructions),
          'https://www.google.com/maps/dir/?api=1&destination=31.420000,73.080000');
    });

    test('drops punctuation that ends the sentence', () {
      expect(findMapsLink('See https://www.google.com/maps?q=31.4,73.0.'),
          'https://www.google.com/maps?q=31.4,73.0');
    });

    test('returns null when the text has no maps link', () {
      expect(findMapsLink('Irrigate the north block before noon.'), isNull);
      expect(findMapsLink('https://example.com/maps/abc'), isNull);
    });
  });
}
