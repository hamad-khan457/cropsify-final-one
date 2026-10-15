import 'package:cropsify/data/models/support.dart';
import 'package:flutter_test/flutter_test.dart';

/// The shapes `/support` sends, as the server sends them: snake_case, and the
/// request number (BIGSERIAL) as a string.
void main() {
  test('help centre: FAQs, contact and the open count', () {
    final h = SupportHome.fromJson({
      'contact': {'email': 'help@x.pk', 'phone': '+92300', 'hours': '9–5'},
      'activeTickets': 2,
      'faqs': [
        {
          'id': 'f1', 'slug': 'start-worker-checkin', 'category': 'getting_started',
          'question': 'How do I mark my attendance?', 'answer': 'Press the big button.',
          'question_ur': 'میں حاضری کیسے لگاؤں؟', 'answer_ur': '  ',
        },
      ],
    });
    expect(h.contact.email, 'help@x.pk');
    expect(h.activeTickets, 2);
    final f = h.faqs.single;
    expect(f.questionIn('ur'), 'میں حاضری کیسے لگاؤں؟');
    // Blank Urdu falls back to English rather than showing nothing.
    expect(f.answerUr, isNull);
    expect(f.answerIn('ur'), 'Press the big button.');
    expect(f.questionIn('en'), 'How do I mark my attendance?');
  });

  test('a missing contact block falls back to the built-in one', () {
    expect(SupportHome.fromJson({}).contact.email, SupportContact.fallback.email);
  });

  test('FAQ search needs every word, in any case', () {
    const f = SupportFaq(
        id: '1', slug: 's', category: 'account',
        question: 'I forgot my password', answer: 'Tap Forgot password on the sign-in screen.');
    expect(f.matches('PASSWORD'), isTrue);
    expect(f.matches('forgot sign-in'), isTrue);
    expect(f.matches('password wages'), isFalse);
    expect(f.matches(' '), isFalse);
  });

  test('a request and its conversation', () {
    final t = SupportTicket.fromJson({
      'id': 't1', 'ref': '1042', 'topic': 'app_problem', 'subject': 'Map blank',
      'priority': 'medium', 'status': 'answered', 'rating': null,
      'last_message_at': '2026-10-14T09:00:00.000Z',
      'messages': [
        {'id': 'm1', 'from_staff': false, 'body': 'It is blank', 'attachment_id': 'a1'},
        {'id': 'm2', 'from_staff': true, 'body': 'Try again now', 'author_name': 'Cropsify support'},
      ],
    });
    expect(t.ref, 1042);
    expect(t.awaitingYou, isTrue);
    expect(t.isResolved, isFalse);
    expect(t.statusLabel, 'Replied — your turn');
    expect(t.messages.map((m) => m.fromStaff), [false, true]);
    expect(t.messages.first.attachmentId, 'a1');
    expect(t.lastMessageAt, isNotNull);
  });

  test('every topic has a label; an unknown one reads as "Something else"', () {
    expect(supportTopicLabel('billing'), 'Payment & plan');
    expect(supportTopicLabel('nope'), 'Something else');
  });
}
