import 'dart:io';

import 'package:cropsify/data/api/app_exception.dart';
import 'package:cropsify/data/offline/local_store.dart';
import 'package:cropsify/data/offline/offline_cache.dart';
import 'package:cropsify/data/offline/outbox.dart';
import 'package:cropsify/data/offline/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory docs;

  setUp(() async {
    docs = await Directory.systemTemp.createTemp('cropsify-offline-');
    LocalStore.instance.documentsDir = () async => docs;
    await LocalStore.instance.setUser('user-1');
  });

  tearDown(() async {
    await LocalStore.instance.wipe();
    if (docs.existsSync()) await docs.delete(recursive: true);
  });

  test('ids are version-4 UUIDs, as the server\'s Idempotency-Key requires', () {
    final re = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
    final ids = {for (var i = 0; i < 200; i++) newUuid()};
    expect(ids.length, 200);
    expect(ids.every(re.hasMatch), isTrue);
  });

  group('Outbox', () {
    test('survives the app closing: saved, then read back in order', () async {
      final box = Outbox();
      await box.add(OutboxType.checkIn, {'lat': 33.6, 'lng': 73.0});
      await box.add(OutboxType.text, {'threadId': 't1', 'body': 'Pump fixed', 'to': 'Bilal'});

      final reopened = Outbox();
      await reopened.load();
      expect(reopened.items.map((i) => i.type), [OutboxType.checkIn, OutboxType.text]);
      expect(reopened.items[1].payload['body'], 'Pump fixed');
      expect(reopened.items[1].label, 'Message to Bilal');
    });

    test('copies a photo out of the camera\'s temp file, and deletes it when done', () async {
      final photo = File('${docs.path}/camera_tmp.jpg')..writeAsBytesSync([1, 2, 3]);
      final box = Outbox();
      final item = await box.add(OutboxType.taskProof, {'taskId': 'x'}, files: [photo.path]);

      photo.deleteSync(); // the camera cleans up its temp folder
      final kept = File(item.files.single);
      expect(kept.existsSync(), isTrue);
      expect(kept.readAsBytesSync(), [1, 2, 3]);

      await box.remove(item.id);
      expect(kept.existsSync(), isFalse);
      expect(box.isEmpty, isTrue);
    });

    test('belongs to one user: another user signing in sees nothing, sign-out wipes it', () async {
      await Outbox().add(OutboxType.checkOut, {});
      await LocalStore.instance.setUser('user-2');
      final other = Outbox();
      await other.load();
      expect(other.isEmpty, isTrue);

      await LocalStore.instance.setUser('user-1');
      await LocalStore.instance.wipe();
      await LocalStore.instance.setUser('user-1');
      final after = Outbox();
      await after.load();
      expect(after.isEmpty, isTrue);
    });
  });

  group('SyncService', () {
    Future<Outbox> queue(List<OutboxType> types) async {
      final box = Outbox();
      for (final t in types) {
        await box.add(t, {'n': t.name});
      }
      return box;
    }

    test('sends everything in order and empties the queue', () async {
      final box = await queue([OutboxType.taskProof, OutboxType.taskSubmit]);
      final sent = <OutboxType>[];
      final result = await SyncService(outbox: box, execute: (i) async => sent.add(i.type)).drain();
      expect(sent, [OutboxType.taskProof, OutboxType.taskSubmit]); // proof before submit
      expect(result.sent, 2);
      expect(box.isEmpty, isTrue);
    });

    test('no signal: stops at once and keeps everything', () async {
      final box = await queue([OutboxType.checkIn, OutboxType.text]);
      var calls = 0;
      final result = await SyncService(
        outbox: box,
        execute: (_) async {
          calls++;
          throw const AppException('Cannot reach the server', statusCode: 0);
        },
      ).drain();
      expect(result.offline, isTrue);
      expect(calls, 1);
      expect(box.length, 2);
      expect(box.items.every((i) => !i.failed), isTrue);
    });

    test('a refusal (4xx) marks that item failed with the reason, and the rest still go', () async {
      final box = await queue([OutboxType.expense, OutboxType.text]);
      final result = await SyncService(
        outbox: box,
        execute: (i) async {
          if (i.type == OutboxType.expense) {
            throw const AppException('Validation failed', statusCode: 422, fieldErrors: [
              {'field': 'description', 'message': 'Describe what this was for, in at least 20 characters'},
            ]);
          }
        },
      ).drain();
      expect(result.sent, 1);
      expect(result.failed, 1);
      expect(box.items.single.failed, isTrue);
      expect(box.items.single.lastError, 'Describe what this was for, in at least 20 characters');
    });

    test('a server hiccup (5xx) or "still processing" (409) is retried later, not failed', () async {
      for (final code in [500, 409]) {
        final box = await queue([OutboxType.jobDone]);
        await SyncService(
          outbox: box,
          execute: (_) async => throw AppException('busy', statusCode: code),
        ).drain();
        expect(box.items.single.failed, isFalse, reason: 'status $code');
        await box.remove(box.items.single.id);
      }
    });

    test('a failed item can be retried', () async {
      final box = await queue([OutboxType.expense]);
      var refuse = true;
      final sync = SyncService(
        outbox: box,
        execute: (_) async {
          if (refuse) throw const AppException('no', statusCode: 422);
        },
      );
      await sync.drain();
      expect(box.items.single.failed, isTrue);
      refuse = false;
      await box.retry(box.items.single.id);
      await sync.drain();
      expect(box.isEmpty, isTrue);
    });
  });

  group('OfflineCache', () {
    test('keeps the last good answer per URL, with when it was saved', () async {
      final cache = OfflineCache.instance;
      await cache.save('http://api/tasks?limit=100', {'data': {'tasks': [1, 2]}});
      final hit = await cache.read('http://api/tasks?limit=100');
      expect(hit!.body['data'], {'tasks': [1, 2]});
      expect(DateTime.now().difference(hit.savedAt).inSeconds, lessThan(5));
      expect(await cache.read('http://api/tasks?limit=50'), isNull);
    });

    test('file names are stable and safe', () {
      expect(OfflineCache.keyFor('a'), OfflineCache.keyFor('a'));
      expect(OfflineCache.keyFor('a'), isNot(OfflineCache.keyFor('b')));
      expect(OfflineCache.keyFor('http://x/y?z=1&w=2'), matches(RegExp(r'^[0-9a-f]{8}-\d+$')));
    });
  });
}
