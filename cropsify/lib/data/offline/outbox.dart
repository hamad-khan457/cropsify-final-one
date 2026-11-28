import 'dart:io';

import 'local_store.dart';

/// What can be queued while offline. Landowner approvals and setup are not
/// here on purpose: they are decisions taken with the latest data in front of
/// you, not field work that must not be lost.
enum OutboxType { checkIn, checkOut, jobDone, jobStep, jobProof, taskProof, taskSubmit, expense, text, voice }

/// One piece of field work waiting for a connection.
///
/// [id] doubles as the request's Idempotency-Key, so if the connection drops
/// after the server saved it, the retry is answered from the stored reply
/// instead of saving it twice. Steps that make two requests (upload, then
/// link) carry a second key in [payload] (`uploadKey`).
class OutboxItem {
  final String id;
  final OutboxType type;
  final Map<String, dynamic> payload;

  /// Photos and recordings, copied into the outbox folder when queued — the
  /// camera's temporary file may be gone by the time the signal returns.
  final List<String> files;

  /// When it really happened on the phone. Sent as `occurredAt` for attendance
  /// and as the photo's capture time for proof.
  final DateTime createdAt;
  int attempts;
  String? lastError;

  /// True once the server has refused it (a 4xx): it will not succeed by
  /// trying again, so it waits for the user to retry or discard it.
  bool failed;

  OutboxItem({
    required this.id,
    required this.type,
    required this.payload,
    required this.createdAt,
    this.files = const [],
    this.attempts = 0,
    this.lastError,
    this.failed = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'payload': payload,
        'files': files,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'attempts': attempts,
        'lastError': lastError,
        'failed': failed,
      };

  factory OutboxItem.fromJson(Map<String, dynamic> j) => OutboxItem(
        id: j['id'] as String,
        type: OutboxType.values.byName(j['type'] as String),
        payload: (j['payload'] as Map).cast<String, dynamic>(),
        files: (j['files'] as List? ?? const []).cast<String>(),
        createdAt: DateTime.parse(j['createdAt'] as String),
        attempts: j['attempts'] as int? ?? 0,
        lastError: j['lastError'] as String?,
        failed: j['failed'] == true,
      );

  /// What the sync screen calls it.
  String get label => switch (type) {
        OutboxType.checkIn => 'Check-in',
        OutboxType.checkOut => 'Check-out',
        OutboxType.jobDone => payload['done'] == false ? 'Job marked not done' : 'Job marked done',
        OutboxType.jobStep => 'Step ${payload['step']} done — ${payload['jobTitle'] ?? 'job'}',
        OutboxType.jobProof => 'Job photo — ${payload['jobTitle'] ?? 'job'}',
        OutboxType.taskProof => 'Proof photo — ${payload['taskTitle'] ?? 'task'}',
        OutboxType.taskSubmit => 'Task sent for review — ${payload['taskTitle'] ?? 'task'}',
        OutboxType.expense =>
          'Expense — PKR ${(payload['amountPkr'] as num?)?.toStringAsFixed(0) ?? ''}',
        OutboxType.text => 'Message to ${payload['to'] ?? 'conversation'}',
        OutboxType.voice => 'Voice message to ${payload['to'] ?? 'conversation'}',
      };

  /// [label] for the worker app in Urdu. Only what a worker can queue is
  /// translated; anything else keeps its English label.
  String get labelUr => switch (type) {
        OutboxType.checkIn => 'حاضری',
        OutboxType.checkOut => 'چھٹی',
        OutboxType.jobDone => payload['done'] == false ? 'کام نامکمل نشان زد' : 'کام مکمل نشان زد',
        OutboxType.jobStep => 'مرحلہ ${payload['step']} مکمل — ${payload['jobTitle'] ?? 'کام'}',
        OutboxType.jobProof => 'کام کی تصویر — ${payload['jobTitle'] ?? 'کام'}',
        OutboxType.taskProof => 'تصویری ثبوت — ${payload['taskTitle'] ?? 'کام'}',
        OutboxType.text => 'پیغام — ${payload['to'] ?? 'گفتگو'}',
        OutboxType.voice => 'صوتی پیغام — ${payload['to'] ?? 'گفتگو'}',
        _ => label,
      };
}

/// The queue itself: first in, first out, saved to the phone after every
/// change so it survives the app being closed or the phone restarting.
class Outbox {
  static const _file = 'outbox.json';

  final List<OutboxItem> _items = [];
  List<OutboxItem> get items => List.unmodifiable(_items);
  List<OutboxItem> get pending => _items.where((i) => !i.failed).toList();
  int get length => _items.length;
  bool get isEmpty => _items.isEmpty;

  Future<void> load() async {
    _items.clear();
    final j = await LocalStore.instance.readJson(_file);
    for (final raw in (j?['items'] as List? ?? const [])) {
      try {
        _items.add(OutboxItem.fromJson((raw as Map).cast<String, dynamic>()));
      } catch (_) {
        // An item from an older app version that no longer parses is dropped
        // rather than blocking everything behind it.
      }
    }
  }

  Future<void> _save() =>
      LocalStore.instance.writeJson(_file, {'items': [for (final i in _items) i.toJson()]});

  /// Queue a piece of work. Files are copied into the outbox folder first.
  Future<OutboxItem> add(
    OutboxType type,
    Map<String, dynamic> payload, {
    List<String> files = const [],
    DateTime? at,
  }) async {
    final id = newUuid();
    final kept = <String>[];
    final dir = await LocalStore.instance.dir('outbox');
    for (final path in files) {
      final src = File(path);
      if (dir == null || !src.existsSync()) continue;
      final ext = path.contains('.') ? path.substring(path.lastIndexOf('.')) : '';
      final dest = '${dir.path}/${id}_${kept.length}$ext';
      await src.copy(dest);
      kept.add(dest);
    }
    final item = OutboxItem(
      id: id,
      type: type,
      payload: payload,
      files: kept,
      createdAt: at ?? DateTime.now(),
    );
    _items.add(item);
    await _save();
    return item;
  }

  /// Done (or discarded): forget it and delete its files.
  Future<void> remove(String id) async {
    final i = _items.indexWhere((x) => x.id == id);
    if (i < 0) return;
    for (final f in _items[i].files) {
      try {
        File(f).deleteSync();
      } catch (_) {}
    }
    _items.removeAt(i);
    await _save();
  }

  Future<void> update(OutboxItem item) => _save();

  /// Try a refused item again (after the user fixed what was wrong).
  Future<void> retry(String id) async {
    for (final i in _items) {
      if (i.id == id) {
        i.failed = false;
        i.lastError = null;
      }
    }
    await _save();
  }

  void clearMemory() => _items.clear();
}
