import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

/// Files on the phone for the signed-in user: the read cache (last copy of
/// every screen's data) and the outbox (work waiting for a connection).
///
/// Everything lives under `documents/offline/<userId>/`, so two people sharing
/// a phone never see each other's farm, and sign-out deletes the folder.
/// Plain JSON files — no database package — because the data is small and only
/// ever read whole.
class LocalStore {
  LocalStore._();
  static final LocalStore instance = LocalStore._();

  String? _userId;
  Directory? _root;

  /// Overridable in tests, which have no platform channels.
  Future<Directory> Function() documentsDir = getApplicationDocumentsDirectory;

  String? get userId => _userId;

  /// Sign-in: point the store at this user's folder.
  Future<void> setUser(String? userId) async {
    _userId = userId;
    _root = null;
    if (userId == null) return;
    final docs = await documentsDir();
    _root = Directory('${docs.path}/offline/$userId');
    await _root!.create(recursive: true);
  }

  Future<Directory?> dir([String sub = '']) async {
    final root = _root;
    if (root == null) return null;
    if (sub.isEmpty) return root;
    final d = Directory('${root.path}/$sub');
    if (!d.existsSync()) await d.create(recursive: true);
    return d;
  }

  Future<Map<String, dynamic>?> readJson(String name) async {
    final root = _root;
    if (root == null) return null;
    final f = File('${root.path}/$name');
    if (!f.existsSync()) return null;
    try {
      return (jsonDecode(await f.readAsString()) as Map).cast<String, dynamic>();
    } catch (_) {
      return null; // a half-written file is treated as no file
    }
  }

  /// Written to a temp file then renamed, so a crash mid-write never leaves a
  /// corrupt outbox behind.
  Future<void> writeJson(String name, Map<String, dynamic> data) async {
    final root = _root;
    if (root == null) return;
    final f = File('${root.path}/$name');
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    await tmp.rename(f.path);
  }

  /// Sign-out: this user's cache, queue and queued photos leave the phone.
  Future<void> wipe() async {
    final root = _root;
    _root = null;
    _userId = null;
    if (root != null && root.existsSync()) {
      try {
        await root.delete(recursive: true);
      } catch (_) {}
    }
  }
}

/// A random version-4 UUID — the id of a queued action, sent as its
/// Idempotency-Key so a retry can never be applied twice.
String newUuid() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}
