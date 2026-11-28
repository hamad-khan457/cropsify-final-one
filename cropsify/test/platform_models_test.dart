import 'package:cropsify/data/models/farm_models.dart';
import 'package:cropsify/data/models/manager_pay_model.dart';
import 'package:cropsify/data/models/platform_models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Moderation and announcements as the app reads them (M10 FE-2, FR10.14).
void main() {
  group('a hidden message', () {
    final hidden = MessageModel.fromJson({
      'id': 'm1', 'thread_id': 't1', 'sender_id': 'other', 'kind': 'voice',
      'body': '', 'attachment_id': null, 'duration_ms': 4000,
      'hidden_at': '2026-10-23T10:00:00Z', 'created_at': '2026-10-23T09:00:00Z',
    });

    test('keeps its place but is shown as removed, never as a playable voice note', () {
      final bubble = hidden.toChatBubble('me');
      expect(bubble.hidden, isTrue);
      expect(bubble.voice, isFalse);
      expect(bubble.id, 'm1');
    });

    test('an ordinary message is not hidden', () {
      final m = MessageModel.fromJson({'id': 'm2', 'thread_id': 't1', 'body': 'Salam', 'hidden_at': null});
      expect(m.toChatBubble('me').hidden, isFalse);
    });
  });

  test('a rating whose note a moderator hid keeps its stars', () {
    final r = ManagerReview.fromJson(
        {'id': 'r1', 'stars': 2, 'note': null, 'month': '2026-10-01', 'hidden_at': '2026-10-20T00:00:00Z'});
    expect(r.id, 'r1');
    expect(r.stars, 2);
    expect(r.noteHidden, isTrue);
    expect(r.note, isNull);
  });

  test('an announcement carries the language the server chose', () {
    final a = Announcement.fromJson(
        {'id': 'a1', 'title': 'Canal closure', 'body': 'نہر بند ہو گی', 'lang': 'ur'});
    expect(a.isUrdu, isTrue);
    expect(Announcement.fromJson({'id': 'a2', 'title': 'T', 'body': 'B'}).isUrdu, isFalse);
  });

  test('a moderation notice: appealable only when the server says so', () {
    final n = ModerationNotice.fromJson({
      'id': 'n1', 'entityLabel': 'message', 'action': 'hide', 'status': 'actioned',
      'reason': 'Abusive language', 'canAppeal': true, 'content': {'text': 'the words'},
    });
    expect(n.isHide, isTrue);
    expect(n.canAppeal, isTrue);
    expect(n.contentText, 'the words');
    final decided = ModerationNotice.fromJson(
        {'id': 'n2', 'entityLabel': 'message', 'action': 'warn', 'status': 'upheld'});
    expect(decided.canAppeal, isFalse);
  });
}
