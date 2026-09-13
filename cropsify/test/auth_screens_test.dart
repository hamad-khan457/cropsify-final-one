import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';
import 'package:cropsify/screens/onboarding_screen.dart';
import 'package:cropsify/screens/login_screen.dart';
import 'package:cropsify/screens/register_screen.dart';
import 'package:cropsify/screens/otp_screen.dart';
import 'package:cropsify/screens/forgot_screen.dart';

/// Every auth screen is designed against a 390x844 frame, so pump them at
/// exactly that size and assert they lay out without overflow.
Future<void> _pump(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider(
      create: (_) => AppState(),
      child: MaterialApp(theme: buildAppTheme(), home: screen),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Onboarding renders the first slide', (tester) async {
    await _pump(tester, const OnboardingScreen());
    expect(find.text('01'), findsOneWidget);
    expect(find.text('Your estate, observed from anywhere'), findsOneWidget);
    expect(find.text('CONTINUE'), findsOneWidget);
  });

  testWidgets('Onboarding advances to the last slide', (tester) async {
    await _pump(tester, const OnboardingScreen());
    await tester.tap(find.text('CONTINUE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONTINUE'));
    await tester.pumpAndSettle();
    expect(find.text('Counsel, not guesswork'), findsOneWidget);
    expect(find.text('ENTER CROPSIFY'), findsOneWidget);
  });

  testWidgets('Login renders and validates empty fields', (tester) async {
    await _pump(tester, const LoginScreen());
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('PHONE OR EMAIL'), findsOneWidget);
    await tester.tap(find.text('SIGN IN'));
    await tester.pump();
    expect(find.text('Enter both your phone or email and your password.'), findsOneWidget);
  });

  testWidgets('Register validates step one then reaches step two', (tester) async {
    await _pump(tester, const RegisterScreen());
    expect(find.text('Your details'), findsOneWidget);
    await tester.tap(find.text('CONTINUE'));
    await tester.pump();
    expect(find.text('Full name is required.'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), 'Ahmed Raza');
    await tester.enterText(find.byType(TextField).at(1), 'ahmed@email.com');
    await tester.enterText(find.byType(TextField).at(2), '0300-1234567');
    await tester.enterText(find.byType(TextField).at(3), '3520112345671');
    await tester.tap(find.text('CONTINUE'));
    await tester.pumpAndSettle();
    expect(find.text('Role and security'), findsOneWidget);
    expect(find.text('Landowner'), findsOneWidget);
  });

  // A complete code is now checked by the server, so this covers the local
  // guard only: an incomplete code must never reach the network.
  testWidgets('OTP requires all six digits', (tester) async {
    await _pump(tester, const OtpScreen(target: 'ahmed@email.com'));
    expect(find.text('Confirm your email'), findsOneWidget);

    for (var i = 0; i < 3; i++) {
      await tester.enterText(find.byType(TextField).at(i), '9');
      await tester.pump();
    }
    await tester.tap(find.text('VERIFY AND CONTINUE'));
    await tester.pump();
    expect(find.text('Please enter all six digits.'), findsOneWidget);
  });

  // Submitting a valid address now calls the API, so this asserts only the
  // client-side validation -- the network path is covered by backend tests.
  testWidgets('Forgot password validates the email field', (tester) async {
    await _pump(tester, const ForgotScreen());
    expect(find.text('Reset password'), findsOneWidget);
    expect(find.text('SEND RESET LINK'), findsOneWidget);

    await tester.tap(find.text('SEND RESET LINK'));
    await tester.pump();
    expect(find.text('Email is required.'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'not-an-email');
    await tester.tap(find.text('SEND RESET LINK'));
    await tester.pump();
    expect(find.text('Enter a valid email address.'), findsOneWidget);
  });
}
