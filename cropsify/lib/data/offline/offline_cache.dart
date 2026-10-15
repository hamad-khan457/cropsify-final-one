import 'dart:convert';
import 'dart:io';

import 'local_store.dart';

/// The last good copy of every GET the app made, so screens show real farm data
/// with no signal instead of falling back to sample data.
///
/// Used by [ApiService.authGet] only: a successful response is saved; when the
/// server cannot be reached the saved copy is returned instead, with its age.
/// One file per URL, capped at [maxEntries] (oldest dropped).
class OfflineCache {
  OfflineCache._();
  static final OfflineCache instance = OfflineCache._();

  static const maxEntries = 300;

  /// FNV-1a (32-bit) of the URL plus its length: a stable, filesystem-safe file
  /// name. A collision only costs a cache miss — [read] checks the stored URL.
  static String keyFor(String url) {
    var hash = 0x811c9dc5;
    for (final c in utf8.encode(url)) {
      hash ^= c;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return '${hash.toRadixString(16).padLeft(8, '0')}-${url.length}';
  }

  Future<void> save(String url, Map<String, dynamic> body) async {
    final dir = await LocalStore.instance.dir('cache');
    if (dir == null) return;
    try {
      final f = File('${dir.path}/${keyFor(url)}.json');
      await f.writeAsString(jsonEncode({
        'url': url,
        'savedAt': DateTime.now().toUtc().toIso8601String(),
        'body': body,
      }));
      _trim(dir);
    } catch (_) {
      // A full disk must not break a request that already succeeded.
    }
  }

  /// The saved response for [url] and when it was saved, or null.
  Future<({Map<String, dynamic> body, DateTime savedAt})?> read(String url) async {
    final dir = await LocalStore.instance.dir('cache');
    if (dir == null) return null;
    final f = File('${dir.path}/${keyFor(url)}.json');
    if (!f.existsSync()) return null;
    try {
      final j = (jsonDecode(await f.readAsString()) as Map).cast<String, dynamic>();
      if (j['url'] != url) return null; // a hash collision is a miss
      return (
        body: (j['body'] as Map).cast<String, dynamic>(),
        savedAt: DateTime.parse(j['savedAt'] as String),
      );
    } catch (_) {
      return null;
    }
  }

  int _writes = 0;

  /// Every 25 writes, drop the oldest files beyond [maxEntries].
  void _trim(Directory dir) {
    if (++_writes % 25 != 0) return;
    try {
      final files = dir.listSync().whereType<File>().toList()
        ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      for (final f in files.skip(maxEntries)) {
        f.deleteSync();
      }
    } catch (_) {}
  }
}
