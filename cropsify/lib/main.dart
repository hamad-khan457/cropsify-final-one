import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'l10n/l10n.dart';
import 'manager_theme.dart';
import 'state/app_state.dart';
import 'theme.dart';
import 'screens/notification_router.dart';
import 'screens/splash_screen.dart';

void main() {
  runApp(const CropsifyApp());
}

class CropsifyApp extends StatelessWidget {
  const CropsifyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => AppState(),
      child: const _NotificationRoot(),
    );
  }
}

/// Owns the navigator, so a tapped phone notification can open its screen from
/// outside any widget, and keeps the in-app feed current:
///  * re-read when the app comes back to the foreground — whatever arrived
///    while it was away is there the moment it is opened;
///  * every minute while open, but only when push is not active on this phone
///    (Firebase not set up, or notifications refused) — with push, a message
///    arriving triggers the refresh itself.
class _NotificationRoot extends StatefulWidget {
  const _NotificationRoot();

  @override
  State<_NotificationRoot> createState() => _NotificationRootState();
}

class _NotificationRootState extends State<_NotificationRoot> with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();
  late final AppState _app;
  Timer? _poll;
  bool _foreground = true;

  static const _pollEvery = Duration(seconds: 60);

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    _app.onPushOpened = _openFromPush;
    _wasSignedIn = _app.isAuthenticated;
    _app.addListener(_onSignedOutElsewhere);
    WidgetsBinding.instance.addObserver(this);
    _poll = Timer.periodic(_pollEvery, (_) {
      if (_foreground && _app.isAuthenticated && !_app.pushActive) _refreshFeed();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _app.removeListener(_onSignedOutElsewhere);
    _app.onPushOpened = null;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    // The live message socket closes when the app is put away and reopens on
    // return. Not on `inactive`: a permission dialog or the notification shade
    // is not leaving the app.
    if (state == AppLifecycleState.paused) _app.setForeground(false);
    if (_foreground) _app.setForeground(true);
    if (_foreground && _app.isAuthenticated) {
      _refreshFeed();
      // Coming back to the app is a good moment to send work saved offline.
      if (_app.outbox.pending.isNotEmpty) _app.syncNow();
    }
  }

  bool _wasSignedIn = false;

  /// The session ended without the user signing out here — logged out from
  /// another phone, or the refresh token expired. Whatever screen was open, go
  /// back to the root (which is now the login screen) and say why.
  void _onSignedOutElsewhere() {
    final signedIn = _app.isAuthenticated;
    if (_wasSignedIn && !signedIn && !_app.signingOut) {
      final nav = _navigator.currentState;
      nav?.popUntil((r) => r.isFirst);
      final ctx = _navigator.currentContext;
      if (ctx != null) {
        ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(const SnackBar(
          content: Text('You were logged out of this phone. Please sign in again.'),
        ));
      }
    }
    _wasSignedIn = signedIn;
  }

  void _refreshFeed() {
    _app.loadNotifications().catchError((Object _) {});
  }

  /// A tapped phone notification. Until the signed-in shell is on screen (the
  /// app was launched by the tap and is still on the splash), it waits in
  /// [AppState.pendingPushOpen]; AppShell opens it once it is built — pushing a
  /// screen over the splash would be replaced by the splash's own navigation.
  void _openFromPush(Map<String, dynamic> data) {
    final nav = _navigator.currentState;
    if (nav == null || !_app.isAuthenticated || !_app.shellReady) {
      _app.pendingPushOpen = data;
      return;
    }
    openNotification(
      nav,
      app: _app,
      id: data['notificationId'] as String?,
      type: data['type'] as String?,
      entityId: data['entityId'] as String?,
    );
    _refreshFeed();
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilt only when the language or role changes, not on every notify.
    final locale = context.select<AppState, Locale>((a) => appLocale(role: a.role, lang: a.lang));
    // Managers and landowners share one look (manager_theme.dart); workers and
    // the sign-in screens keep theme.dart's.
    final isManager = context.select<AppState, bool>(
        (a) => a.isAuthenticated && (a.role == 'manager' || a.role == 'landowner'));
    // Every screen (sign-in and all three roles) uses the admin panel's title
    // face; Urdu headings still switch to Nastaliq through styleFor().
    AppText.titleFace = TitleFace.schibsted;
    return MaterialApp(
      title: 'Cropsify',
      navigatorKey: _navigator,
      debugShowCheckedModeBanner: false,
      // Soft corners everywhere: the sign-in screens and all three roles.
      theme: isManager ? buildManagerTheme() : buildAppTheme(soft: true),
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const SplashScreen(),
    );
  }
}
