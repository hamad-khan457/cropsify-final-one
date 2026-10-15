import 'package:cropsify/data/models/manager_model.dart';
import 'package:cropsify/widgets/form_fields.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ManagerModel.fromJson', () {
    test('a profile row carries the email search leaves out', () {
      final m = ManagerModel.fromJson({
        'id': 'm1',
        'full_name': 'Bilal Ahmed',
        'email': 'bilal@example.test',
        'phone': '03001234567',
        'specializations': ['Wheat', ''],
        'avg_rating': '4.50',
        'rating_count': 2,
      });
      expect(m.email, 'bilal@example.test');
      expect(m.specializations, ['Wheat']);
      expect(m.avgRating, 4.5);
      expect(m.assignmentId, isNull);
    });

    test('a search row has no email', () {
      final m = ManagerModel.fromJson({'id': 'm1', 'full_name': 'Bilal Ahmed'});
      expect(m.email, isNull);
    });
  });

  group('PkrField', () {
    test('parses rupees with commas and refuses blank, zero and junk', () {
      expect(PkrField.parse('150,000'), 150000);
      expect(PkrField.parse(' 2500.5 '), 2500.5);
      expect(PkrField.parse(''), isNull);
      expect(PkrField.parse('0'), isNull);
      expect(PkrField.parse('abc'), isNull);
    });

    test('formats a stored amount for pre-filling', () {
      expect(PkrField.format(150000), '150000');
      expect(PkrField.format(2500.5), '2500.50');
    });
  });
}
