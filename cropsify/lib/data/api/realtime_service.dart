import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show debugPrint;

import 'api_config.dart';
import 'api_service.dart';

/// One event pushed by the server: `{ event, data }`.
class RealtimeEvent {
  final String name;
  final Map<String, dynamic> data;
  const RealtimeEvent(this.name, this.data);
}

/// The live connection to the server: one WebSocket while the app is open and
/// signed in, over which the server pushes what changed (today, new messages)
/// instead of the app asking every few seconds.
///
/// Receive only — everything the app does still goes through [ApiService], so
/// the offline outbox and idempotency keep working. Authenticated with the same
/// access token; the server closes the socket when that token expires, and this
/// reconnects with a fresh one. Any drop is retried with a growing delay (1 s
/// doubling to 30 s) until [disconnect] is called.
class RealtimeService {
  static final RealtimeService _instance = RealtimeService._();
  RealtimeService._();
  factory RealtimeService() => _instance;

  static const _connectTimeout = Duration(seconds: 15);
  static const _maxRetryDelay = Duration(seconds: 30);

  WebSocket? _socket;
  bool _wanted = false;
  bool _opening = false;
  int _attempt = 0;
  Timer? _retry;

  final _events = StreamController<RealtimeEvent>.broadcast();
  final _connection = StreamController<bool>.broadcast();

  Stream<RealtimeEvent> get events => _events.stream;

  /// True each time the socket comes up, false when it drops. Something may
  /// have been missed while it was down, so "up" is the moment to re-read.
  Stream<bool> get connection => _connection.stream;

  bool get isConnected => _socket != null;

  /// Open the socket and keep it open. Safe to call when already connected.
  void connect() {
    _wanted = true;
    _retry?.cancel();
    _open();
  }

  /// Close it and stop reconnecting: signed out, or the app went to the
  /// background (push covers that).
  Future<void> disconnect() async {
    _wanted = false;
    _retry?.cancel();
    _attempt = 0;
    final socket = _socket;
    _socket = null;
    if (socket != null) {
      _connection.add(false);
      await socket.close(WebSocketStatus.normalClosure);
    }
  }

  Future<void> _open() async {
    if (!_wanted || _socket != null || _opening) return;
    _opening = true;
    try {
      final token = await ApiService().validToken();
      final socket = await WebSocket.connect(
        ApiConfig.realtime,
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(_connectTimeout);
      if (!_wanted) {
        await socket.close(WebSocketStatus.normalClosure);
        return;
      }
      // Keeps NAT and mobile-carrier middleboxes from dropping an idle socket.
      socket.pingInterval = const Duration(seconds: 25);
      _socket = socket;
      _attempt = 0;
      socket.listen(
        _onFrame,
        onDone: () => _onDropped(socket),
        onError: (Object _) => _onDropped(socket),
        cancelOnError: true,
      );
      _connection.add(true);
    } catch (e) {
      // Offline, server down, or a backend without the socket: try again later.
      debugPrint('[realtime] could not connect: $e');
      _scheduleRetry();
    } finally {
      _opening = false;
    }
  }

  void _onFrame(dynamic raw) {
    if (raw is! String) return;
    try {
      final frame = jsonDecode(raw) as Map<String, dynamic>;
      final data = frame['data'];
      _events.add(RealtimeEvent(
        '${frame['event']}',
        data is Map ? data.cast<String, dynamic>() : const {},
      ));
    } catch (_) {
      // A frame this build does not understand is ignored, not fatal.
    }
  }

  void _onDropped(WebSocket socket) {
    if (!identical(_socket, socket)) return;
    _socket = null;
    _connection.add(false);
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (!_wanted) return;
    _retry?.cancel();
    final seconds = min(pow(2, _attempt).toInt(), _maxRetryDelay.inSeconds);
    _attempt++;
    _retry = Timer(Duration(seconds: seconds), _open);
  }
}
