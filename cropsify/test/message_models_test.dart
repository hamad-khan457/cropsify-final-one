import 'package:cropsify/data/models/farm_models.dart';
import 'package:cropsify/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('voice durations read as m:ss', () {
    expect(formatVoiceDuration(0), '0:00');
    expect(formatVoiceDuration(12400), '0:12');
    expect(formatVoiceDuration(65000), '1:05');
  });

  group('MessageModel', () {
    test('a voice message becomes a playable voice bubble', () {
      final m = MessageModel.fromJson({
        'id': 'm1', 'thread_id': 't1', 'sender_id': 'me', 'kind': 'voice', 'body': '',
        'attachment_id': 'a1', 'duration_ms': 12400, 'created_at': '2026-10-12T10:00:00Z',
      });
      final b = m.toChatBubble('me');
      expect(b.me, isTrue);
      expect(b.voice, isTrue);
      expect(b.audioId, 'a1');
      expect(b.dur, '0:12');
      expect(b.at, isNotNull);
    });

    test('an older row without a kind is text', () {
      final m = MessageModel.fromJson({'id': 'm2', 'thread_id': 't1', 'body': 'hello'});
      expect(m.isVoice, isFalse);
      expect(m.toChatBubble('me').text, 'hello');
    });

    test('a message pushed live reads like a row of the conversation', () {
      // The `message.new` socket frame carries the same row as GET /threads/:id.
      final m = MessageModel.fromJson({
        'id': 'm3', 'thread_id': 't1', 'sender_id': 'other', 'sender_name': 'Saad Iqbal',
        'kind': 'text', 'body': 'Water the north field', 'created_at': '2026-10-19T09:00:00Z',
      });
      final b = m.toChatBubble('me');
      expect(b.id, 'm3'); // how the thread screen avoids showing it twice
      expect(b.me, isFalse);
      expect(b.text, 'Water the north field');
    });
  });

  group('ThreadModel', () {
    test('the preview names a voice message instead of showing an empty line', () {
      final t = ThreadModel.fromJson({
        'id': 't1', 'kind': 'manager_worker', 'parcel_id': 'p1', 'parcel_name': 'Plot A',
        'other_user_id': 'u2', 'other_user_name': 'Imran Shah', 'other_user_role': 'worker',
        'last_message_kind': 'voice', 'last_message_duration_ms': 65000, 'unread_count': 2,
      });
      final info = t.toThreadInfo();
      expect(info.preview, 'Voice message · 1:05');
      expect(info.role, 'worker');
      expect(info.unread, 2);
      expect(info.initials, 'IS');
    });

    test('a text preview is the last line', () {
      final t = ThreadModel.fromJson({
        'id': 't1', 'parcel_id': 'p1', 'other_user_id': 'u2', 'other_user_name': 'Bilal',
        'other_user_role': 'manager', 'last_message': 'Water the east block', 'last_message_kind': 'text',
      });
      expect(t.preview, 'Water the east block');
      expect(t.kind, 'landowner_manager');
    });
  });

  test('ChatContact reads a contacts row', () {
    final c = ChatContact.fromJson({
      'user_id': 'u1', 'full_name': 'Sana Iqbal', 'role': 'manager',
      'parcel_id': 'p1', 'parcel_name': 'Alipur01',
    });
    expect(c.role, 'manager');
    expect(c.parcelName, 'Alipur01');
    expect(c.initials, 'SI');
  });
}
