import 'package:cropsify/screens/change_email_screen.dart';
import 'package:cropsify/screens/forgot_screen.dart';
import 'package:cropsify/screens/login_screen.dart';
import 'package:cropsify/screens/onboarding_screen.dart';
import 'package:cropsify/screens/otp_screen.dart';
import 'package:cropsify/screens/register_screen.dart';
import 'package:cropsify/screens/splash_screen.dart';
import 'package:cropsify/data/models/registration_draft.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

Future<void> _pump(WidgetTester tester, Widget screen, {Size size = const Size(390, 844), double scale = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider(
    create: (_) => AppState(),
    child: MaterialApp(
      theme: buildAppTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: screen,
    ),
  ));
  await tester.pump();
}

TextField _field(WidgetTester tester, int i) => tester.widget<TextField>(find.byType(TextField).at(i));

void main() {
  testWidgets('the eye button shows and hides the password', (tester) async {
    await _pump(tester, const LoginScreen());
    expect(_field(tester, 1).obscureText, isTrue);

    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(_field(tester, 1).obscureText, isFalse);

    await tester.tap(find.byTooltip('Hide password'));
    await tester.pump();
    expect(_field(tester, 1).obscureText, isTrue);
  });

  testWidgets('the label sits inside the box and floats above it once typed in', (tester) async {
    await _pump(tester, const LoginScreen());
    final label = find.text('Phone or email');
    final before = tester.getTopLeft(label).dy;
    await tester.enterText(find.byType(TextField).first, 'ahmed@email.com');
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(label).dy, lessThan(before));
  });

  testWidgets('a role is picked by tapping its card', (tester) async {
    await _pump(tester, const RegisterScreen());
    await tester.enterText(find.byType(TextField).at(0), 'Ahmed Raza');
    await tester.enterText(find.byType(TextField).at(1), 'ahmed@email.com');
    await tester.enterText(find.byType(TextField).at(2), '0300-1234567');
    await tester.enterText(find.byType(TextField).at(3), '3520112345671');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Landowner'), findsOneWidget);
    expect(find.text('Manager'), findsOneWidget);
    expect(find.text('Worker'), findsOneWidget);
    // Two password fields, each with its own eye.
    expect(find.byTooltip('Show password'), findsNWidgets(2));

    await tester.tap(find.text('Worker'));
    await tester.pump();
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
  });

  const draft = RegistrationDraft(
      fullName: 'Ahmed Raza', email: 'ahmed@email.com', phone: '03001234567', cnic: '35201-1234567-1',
      password: 'Secret123', role: 'Landowner');

  for (final scale in [1.0, 1.3]) {
    final screens = <String, Widget>{
      'intro slides': const OnboardingScreen(),
      'sign in': const LoginScreen(),
      'create account': const RegisterScreen(),
      'code': const OtpScreen(target: 'ahmed@email.com', draft: draft),
      'reset password': const ForgotScreen(),
      'change email': const ChangeEmailScreen(draft: draft),
    };
    for (final e in screens.entries) {
      testWidgets('${e.key} fits a small phone at text x$scale', (tester) async {
        await _pump(tester, e.value, size: const Size(360, 640), scale: scale);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('the splash draws in the theme without overflow', (tester) async {
    await _pump(tester, const SplashScreen(), size: const Size(360, 640));
    expect(find.text('Cropsify'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // Let the splash finish so no timer is left running.
    await tester.pump(const Duration(seconds: 3));
  });
}
