import 'dart:convert';

import 'package:cropsify/data/api/sse.dart';
import 'package:cropsify/data/models/assistant_model.dart';
import 'package:cropsify/data/repositories/assistant_repository.dart';
import 'package:cropsify/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// The bytes of an SSE stream, split at awkward places like a real socket.
Stream<List<int>> chunked(String text, {int size = 7}) async* {
  final bytes = utf8.encode(text);
  for (var i = 0; i < bytes.length; i += size) {
    yield bytes.sublist(i, i + size > bytes.length ? bytes.length : i + size);
  }
}

const doneData = {
  'route': 'knowledge',
  'lang': 'ur',
  'message': {'id': 'm1', 'content': 'گندم نومبر میں کاشت کریں [1]'},
  'citations': [
    {'n': 1, 'chunkId': 'pb-pp-wheat-2023-24:0012', 'title': 'Production plan for wheat 2023-24',
     'publisher': 'Agriculture Department, Punjab', 'country': 'PK', 'edition': '2023-24',
     'pageStart': 14, 'pageEnd': 15, 'section': 'Sowing'},
  ],
  'warnings': ['Results from IN are foreign guidance.'],
  'diagnosis': null,
};

void main() {
  test('SSE events are parsed across chunk boundaries, including multi-byte Urdu', () async {
    final stream = [
      ': keep-alive',
      'event: meta',
      'data: {"intent":"kb_question","lang":"ur","route":"knowledge"}',
      '',
      'event: token',
      'data: {"text":"گندم "}',
      '',
      'event: done',
      'data: ${jsonEncode({'success': true, 'message': 'Answered', 'data': doneData})}',
      '',
    ].join('\n');
    final events = await parseSse(chunked(stream)).toList();
    expect(events.map((e) => e.event), ['meta', 'token', 'done']);
    expect(events[1].data['text'], 'گندم ');
  });

  test('an event that is not a JSON object is skipped, not fatal', () async {
    final events = await parseSse(chunked('event: token\ndata: not json\n\nevent: token\ndata: {"text":"ok"}\n\n')).toList();
    expect(events.single.data['text'], 'ok');
  });

  test('events become typed assistant events', () {
    expect(toAssistantEvent(const SseEvent('token', {'text': 'a'})), isA<AssistantToken>());
    expect((toAssistantEvent(const SseEvent('error', {'success': false, 'message': 'boom'})) as AssistantFailed).message,
        'boom');
    final done = toAssistantEvent(const SseEvent('done', {'success': true, 'data': doneData})) as AssistantDone;
    final m = done.reply.toChatMessage();
    expect(m.text, 'گندم نومبر میں کاشت کریں [1]');
    expect(m.isUrduScript, isTrue);
    expect(m.sources.single.pages, 'pp. 14-15');
    expect(m.sources.single.country, 'PK');
    expect(m.warnings, ['Results from IN are foreign guidance.']);
    expect(toAssistantEvent(const SseEvent('unknown', {})), isNull);
  });

  test('a diagnosis question carries its options for quick replies', () {
    final reply = AssistantReply.fromJson({
      ...doneData,
      'route': 'diagnosis',
      'citations': const [],
      'diagnosis': {
        'id': 'what_seen',
        'text': 'What do you see?',
        'options': [
          {'n': 1, 'label': 'Yellow powder'},
          {'n': 2, 'label': 'Insects'},
        ],
      },
    });
    expect(reply.options, ['Yellow powder', 'Insects']);
  });

  test('stored turns read back with their role, sources and failure', () {
    final m = chatMessageFromJson({'role': 'assistant', 'content': 'x', 'citations': doneData['citations'],
                                   'warnings': const [], 'status': 'failed'});
    expect(m.me, isFalse);
    expect(m.failed, isTrue);
    expect(m.sources.single.n, 1);
    expect(const ChatMessage(me: true, text: 'wheat گندم').isUrduScript, isFalse);
  });
}
