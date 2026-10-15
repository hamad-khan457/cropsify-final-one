import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui' show Color;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../firebase_options.dart';

/// Phone push notifications: Firebase Cloud Messaging for delivery, and
/// flutter_local_notifications to draw a message that arrives while the app is
/// open (Android shows nothing on its own in the foreground).
///
/// Firebase is the transport only — sign-in stays our own JWT. Held by
/// [AppState] like the disease model: no UI, no network of its own beyond FCM,
/// and started only after sign-in so the permission prompt comes when it makes
/// sense rather than on the splash screen.
///
/// Off — quietly — until Firebase is configured (docs/PUSH-SETUP.md): every
/// method is then a no-op and [isActive] stays false.
class PushService {
  /// Channel ids, matching the server's choice in notification.service.js
  /// buildMessage(): urgent types (weather, crop anomaly, escalation, budget)
  /// make a sound and pop up; routine ones arrive quietly.
  static const urgentChannel = AndroidNotificationChannel(
    'urgent',
    'Urgent farm alerts',
    description: 'Extreme weather, crop disease or anomalies, overdue escalations, budget alerts',
    importance: Importance.high,
  );
  static const generalChannel = AndroidNotificationChannel(
    'general',
    'Farm updates',
    description: 'Tasks, expenses, messages and daily briefings',
    importance: Importance.defaultImportance,
  );

  final FlutterLocalNotificationsPlugin _local = FlutterLocalNotificationsPlugin();
  final List<StreamSubscription<dynamic>> _subs = [];

  bool _firebaseReady = false;
  bool _started = false;

  /// True once Firebase is set up and the phone has a push token.
  bool isActive = false;

  /// Bring up Firebase and start listening. Safe to call more than once.
  ///
  /// [onToken] — the phone's FCM token, now and whenever it changes; send it to
  ///   the server so notifications can be addressed to this phone.
  /// [onMessage] — a push arrived while the app is open (refresh the feed).
  /// [onOpen] — the user tapped a notification; carries the server's data
  ///   (`notificationId`, `type`, `entityType`, `entityId`).
  Future<void> start({
    required Future<void> Function(String token, String platform) onToken,
    required void Function() onMessage,
    required void Function(Map<String, dynamic> data) onOpen,
  }) async {
    if (_started || kIsWeb) return;
    if (!await _initFirebase()) return;
    _started = true;

    try {
      final messaging = FirebaseMessaging.instance;

      // Android 13+ and iOS ask the user; older Android grants it at install.
      final settings = await messaging.requestPermission(alert: true, badge: true, sound: true);
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        debugPrint('[push] notifications are turned off for Cropsify on this phone');
      }

      // iOS draws pushes in the foreground itself when asked to; Android does
      // not, which is what the local plugin is for.
      await messaging.setForegroundNotificationPresentationOptions(
          alert: true, badge: true, sound: true);
      await _initLocal(onOpen);

      final platform = Platform.isIOS ? 'ios' : 'android';
      final token = await messaging.getToken();
      if (token != null) {
        isActive = true;
        await onToken(token, platform);
      }
      _subs.add(messaging.onTokenRefresh.listen((t) => onToken(t, platform)));

      _subs.add(FirebaseMessaging.onMessage.listen((message) {
        onMessage();
        if (!Platform.isIOS) _showLocal(message);
      }));
      _subs.add(FirebaseMessaging.onMessageOpenedApp.listen((m) => onOpen(m.data)));

      // Opened from a notification while the app was not running at all.
      final initial = await messaging.getInitialMessage();
      if (initial != null) onOpen(initial.data);
    } catch (e) {
      // Push must never stop the app from working.
      debugPrint('[push] could not start: $e');
    }
  }

  /// Sign-out: stop listening and drop this phone's token, so the next person
  /// to sign in here gets a fresh one and nothing meant for the last user.
  Future<void> stop() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    if (_started) {
      try {
        await FirebaseMessaging.instance.deleteToken();
      } catch (_) {
        // Offline: the server-side unregister already happened or will be pruned.
      }
    }
    _started = false;
    isActive = false;
  }

  /// The current token, for unregistering it on sign-out. Null when push is off.
  Future<String?> currentToken() async {
    if (!_firebaseReady) return null;
    try {
      return await FirebaseMessaging.instance.getToken();
    } catch (_) {
      return null;
    }
  }

  Future<bool> _initFirebase() async {
    if (_firebaseReady) return true;
    _firebaseReady = await initFirebase();
    if (_firebaseReady) FirebaseMessaging.onBackgroundMessage(firebaseBackgroundHandler);
    return _firebaseReady;
  }

  Future<void> _initLocal(void Function(Map<String, dynamic>) onOpen) async {
    await _local.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_cropsify'),
        // Permission is asked through FirebaseMessaging above, not twice.
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload == null || payload.isEmpty) return;
        try {
          onOpen((jsonDecode(payload) as Map).cast<String, dynamic>());
        } catch (_) {}
      },
    );

    final android = _local.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(urgentChannel);
    await android?.createNotificationChannel(generalChannel);
  }

  /// Draw a push that arrived while the app is open, on the channel the server
  /// chose, carrying its data so a tap opens the same screen as from the tray.
  Future<void> _showLocal(RemoteMessage message) async {
    final n = message.notification;
    if (n == null) return;
    final channel =
        message.notification?.android?.channelId == urgentChannel.id ? urgentChannel : generalChannel;
    await _local.show(
      message.messageId.hashCode,
      n.title,
      n.body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          channel.id,
          channel.name,
          channelDescription: channel.description,
          importance: channel.importance,
          priority: channel == urgentChannel ? Priority.high : Priority.defaultPriority,
          icon: 'ic_stat_cropsify',
          color: const Color(0xFF16281E),
        ),
      ),
      payload: jsonEncode(message.data),
    );
  }
}

/// Initialise Firebase from the generated options, or from the native config
/// files alone. False — never an exception — when neither exists.
Future<bool> initFirebase() async {
  if (Firebase.apps.isNotEmpty) return true;
  try {
    final options = DefaultFirebaseOptions.currentPlatform;
    if (options != null) {
      await Firebase.initializeApp(options: options);
    } else {
      // google-services.json / GoogleService-Info.plist without the Dart file.
      await Firebase.initializeApp();
    }
    return true;
  } catch (e) {
    debugPrint('[push] Firebase is not set up — push notifications are off ($e)');
    return false;
  }
}

/// A push that arrives while the app is in the background or closed. Android
/// and iOS draw the notification themselves from its `notification` part, so
/// there is nothing to do but make Firebase available to the plugin.
@pragma('vm:entry-point')
Future<void> firebaseBackgroundHandler(RemoteMessage message) async {
  await initFirebase();
}
