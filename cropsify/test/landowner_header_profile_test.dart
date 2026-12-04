import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/models/auth_user.dart';
import 'package:cropsify/l10n/l10n.dart';
import 'package:cropsify/screens/edit_profile_screen.dart';
import 'package:cropsify/screens/landowner_shell.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';

/// The landowner's picture and name sit over every main page; a tap on them
/// opens Edit profile.
Future<void> _pump(WidgetTester tester, AppState app) async {
  tester.view.physicalSize = const Size(640, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: app,
    child: MaterialApp(
      theme: buildAppTheme(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const LandownerShell(),
    ),
  ));
  await tester.pump();
}

void main() {
  testWidgets('tapping the landowner name opens Edit profile', (tester) async {
    final app = AppState()
      ..role = 'landowner'
      ..user = const AuthUser(id: 'u1', fullName: 'Hamza Tariq', email: 'h@x.test', role: 'landowner');
    await _pump(tester, app);

    await tester.tap(find.text(app.displayName));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(EditProfileScreen), findsOneWidget);
  });

  testWidgets('before sign-in it says to sign in instead', (tester) async {
    final app = AppState()..role = 'landowner';
    await _pump(tester, app);

    await tester.tap(find.text(app.displayName));
    await tester.pump();

    expect(find.byType(EditProfileScreen), findsNothing);
    final l = AppLocalizations.of(tester.element(find.byType(LandownerShell)));
    expect(find.text(l.menuSignInToEditProfile), findsOneWidget);
    await tester.pump(const Duration(seconds: 5)); // let the toast go
  });
}
