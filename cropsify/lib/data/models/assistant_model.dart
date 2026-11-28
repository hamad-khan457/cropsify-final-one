import '../../models.dart';

/// What happened while the assistant answered: the stream of one question.
sealed class AssistantEvent {
  const AssistantEvent();
}

/// How the question was understood: intent, reply language, route.
class AssistantMeta extends AssistantEvent {
  final String intent;
  final String lang;
  final String route;
  const AssistantMeta({required this.intent, required this.lang, required this.route});
}

/// More of the answer's text, as it is written.
class AssistantToken extends AssistantEvent {
  final String text;
  const AssistantToken(this.text);
}

/// The stored answer, complete.
class AssistantDone extends AssistantEvent {
  final AssistantReply reply;
  const AssistantDone(this.reply);
}

/// The answer failed after it had started; [message] is the server's, in the user's language.
class AssistantFailed extends AssistantEvent {
  final String message;
  const AssistantFailed(this.message);
}

/// The `data` of a finished answer (POST /assistant/sessions/:id/messages).
class AssistantReply {
  final String messageId;
  final String content;
  final String route;
  final String lang;
  final List<ChatSource> sources;
  final List<String> warnings;

  /// A diagnosis question's choices, numbered from 1 in the answer's text.
  final List<String> options;

  const AssistantReply({
    required this.messageId,
    required this.content,
    required this.route,
    required this.lang,
    this.sources = const [],
    this.warnings = const [],
    this.options = const [],
  });

  factory AssistantReply.fromJson(Map<String, dynamic> j) {
    final message = (j['message'] as Map?)?.cast<String, dynamic>() ?? const {};
    final diagnosis = (j['diagnosis'] as Map?)?.cast<String, dynamic>();
    return AssistantReply(
      messageId: (message['id'] as String?) ?? '',
      content: (message['content'] as String?) ?? '',
      route: (j['route'] as String?) ?? '',
      lang: (j['lang'] as String?) ?? 'en',
      sources: [
        for (final c in (j['citations'] as List?) ?? const [])
          ChatSource.fromJson((c as Map).cast<String, dynamic>()),
      ],
      warnings: [for (final w in (j['warnings'] as List?) ?? const []) '$w'],
      options: [
        for (final o in (diagnosis?['options'] as List?) ?? const [])
          '${(o as Map)['label']}',
      ],
    );
  }

  ChatMessage toChatMessage() =>
      ChatMessage(me: false, text: content, sources: sources, warnings: warnings, options: options);
}

/// A stored turn of a conversation (GET /assistant/sessions/:id/messages).
ChatMessage chatMessageFromJson(Map<String, dynamic> j) => ChatMessage(
      me: j['role'] == 'user',
      text: (j['content'] as String?) ?? '',
      sources: [
        for (final c in (j['citations'] as List?) ?? const [])
          ChatSource.fromJson((c as Map).cast<String, dynamic>()),
      ],
      warnings: [for (final w in (j['warnings'] as List?) ?? const []) '$w'],
      failed: j['status'] == 'failed',
    );
