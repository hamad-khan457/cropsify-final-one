import 'package:flutter_test/flutter_test.dart';
import 'package:cropsify/main.dart';

void main() {
  testWidgets('App boots to splash screen', (WidgetTester tester) async {
    await tester.pumpWidget(const CropsifyApp());
    expect(find.text('Cropsify'), findsOneWidget);
    // Let the splash screen's auto-advance timer and transition finish
    // so no timers are left pending when the test tears down.
    await tester.pump(const Duration(milliseconds: 2500));
    await tester.pumpAndSettle();
  });
}
