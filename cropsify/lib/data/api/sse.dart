import 'dart:async';
import 'dart:convert';

/// One Server-Sent Event: its `event:` name and its `data:` decoded as JSON.
class SseEvent {
  final String event;
  final Map<String, dynamic> data;
  const SseEvent(this.event, this.data);
}

/// Server-Sent Events from a byte stream.
///
/// Events are separated by a blank line; `data:` lines of one event are joined
/// with a newline, as the spec says; `:` lines are keep-alive comments. An event
/// whose data is not a JSON object is skipped rather than ending the stream.
Stream<SseEvent> parseSse(Stream<List<int>> bytes) async* {
  var event = 'message';
  final data = <String>[];

  SseEvent? flush() {
    if (data.isEmpty) {
      event = 'message';
      return null;
    }
    final raw = data.join('\n');
    final name = event;
    data.clear();
    event = 'message';
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? SseEvent(name, decoded) : null;
    } on FormatException {
      return null;
    }
  }

  await for (final line in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.isEmpty) {
      final e = flush();
      if (e != null) yield e;
    } else if (line.startsWith(':')) {
      continue;
    } else if (line.startsWith('event:')) {
      event = line.substring(6).trim();
    } else if (line.startsWith('data:')) {
      data.add(line.substring(5).trimLeft());
    }
  }
  final last = flush();
  if (last != null) yield last;
}
