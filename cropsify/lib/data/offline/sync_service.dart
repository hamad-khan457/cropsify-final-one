import '../api/app_exception.dart';
import 'outbox.dart';

/// What one pass over the queue achieved.
class SyncResult {
  final int sent;
  final int failed;

  /// True when the pass stopped because the server could not be reached.
  final bool offline;
  final Set<OutboxType> sentTypes;
  const SyncResult({this.sent = 0, this.failed = 0, this.offline = false, this.sentTypes = const {}});
}

/// Sends the outbox, oldest first, through [execute].
///
/// Order matters — a proof photo must reach the server before the task is sent
/// for review — so the pass stops at the first item that cannot be sent for a
/// reason that may clear on its own:
///  * no connection (status 0), a 5xx, a 401 or a 409 "still processing":
///    stop, keep everything, try again later;
///  * any other 4xx: the server refused this item for good. It is marked
///    failed with the server's message for the user to retry or discard, and
///    the pass carries on with the rest.
/// A success removes the item and its files.
class SyncService {
  final Outbox outbox;
  final Future<void> Function(OutboxItem item) execute;

  SyncService({required this.outbox, required this.execute});

  bool _running = false;
  bool get running => _running;

  Future<SyncResult> drain() async {
    if (_running) return const SyncResult();
    _running = true;
    var sent = 0;
    var failed = 0;
    final types = <OutboxType>{};
    try {
      for (final item in outbox.pending) {
        item.attempts += 1;
        try {
          await execute(item);
          await outbox.remove(item.id);
          sent += 1;
          types.add(item.type);
        } on AppException catch (e) {
          if (_transient(e)) {
            item.lastError = e.isNetwork ? null : e.message;
            await outbox.update(item);
            return SyncResult(sent: sent, failed: failed, offline: e.isNetwork, sentTypes: types);
          }
          item.failed = true;
          final fields = e.fieldErrors ?? const <Map<String, String>>[];
          item.lastError = fields.isNotEmpty ? fields.first['message'] ?? e.message : e.message;
          await outbox.update(item);
          failed += 1;
        }
      }
      return SyncResult(sent: sent, failed: failed, sentTypes: types);
    } finally {
      _running = false;
    }
  }

  static bool _transient(AppException e) =>
      e.isNetwork || e.statusCode == null || e.statusCode! >= 500 ||
      e.statusCode == 401 || e.statusCode == 409 || e.statusCode == 429;
}
