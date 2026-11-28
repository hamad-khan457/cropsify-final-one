import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/models/auth_user.dart';
import 'package:cropsify/screens/edit_profile_screen.dart';
import 'package:cropsify/screens/profile_screen.dart';
import 'package:cropsify/l10n/l10n.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';
import 'package:cropsify/widgets/common.dart';

/// The worker's menu (Profile) and Edit profile follow the اردو switch; the
/// landowner's do not, because their screens are English-only.
Future<void> _pump(WidgetTester tester, AppState app, Widget screen) async {
  tester.view.physicalSize = const Size(390, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(
        theme: buildAppTheme(),
        // As main.dart: Urdu, and with it right to left, only for a worker.
        locale: appLocale(role: app.role, lang: app.lang),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: screen),
    ),
  );
  await tester.pump();
}

AppState _signedIn(String role, {String lang = 'ur'}) => AppState()
  ..role = role
  ..lang = lang
  ..user = AuthUser(id: 'u1', fullName: 'Abdul Rehman', email: 'a@example.test', role: role);

void main() {
  test('only a worker gets Urdu screens', () {
    expect(_signedIn('worker').workerUrdu, isTrue);
    expect(_signedIn('worker', lang: 'en').workerUrdu, isFalse);
    expect(_signedIn('manager').workerUrdu, isFalse);
    expect(_signedIn('landowner').workerUrdu, isFalse);
  });

  test('shared widgets recognise Urdu text', () {
    expect(hasUrdu('پورا نام'), isTrue);
    expect(hasUrdu('Full name'), isFalse);
    expect(hasUrdu('Cropsify مدد'), isTrue);
  });

  testWidgets('the worker menu is in Urdu, right to left', (tester) async {
    await _pump(tester, _signedIn('worker'), const ProfileScreen());

    expect(find.text('پروفائل میں تبدیلی'), findsOneWidget);
    expect(find.text('زبان'), findsOneWidget);
    expect(find.text('اطلاعات'), findsOneWidget);
    expect(find.text('مدد اور رابطہ'), findsOneWidget);
    expect(find.text('سائن آؤٹ'), findsOneWidget);
    expect(find.text('Notifications'), findsNothing);
    expect(Directionality.of(tester.element(find.text('زبان'))), TextDirection.rtl);
  });

  testWidgets('a landowner with the same setting keeps English', (tester) async {
    await _pump(tester, _signedIn('landowner'), const ProfileScreen());

    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('زبان'), findsNothing);
  });

  testWidgets('the worker enters their details in Urdu', (tester) async {
    await _pump(tester, _signedIn('worker'), const EditProfileScreen());

    for (final label in ['پورا نام', 'تعلیم یا مہارت', 'علاقہ', 'تجربہ (سال)', 'محفوظ کریں']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('FULL NAME'), findsNothing);
  });
}
