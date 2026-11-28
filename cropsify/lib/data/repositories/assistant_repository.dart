import '../../models.dart';
import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/assistant_model.dart';

/// Wraps `/assistant`: conversations with the AI assistant (SRS M9). Answers
/// are grounded in the knowledge base and stream back as they are written.
class AssistantRepository {
  final ApiService _api;
  AssistantRepository([ApiService? api]) : _api = api ?? ApiService();

  /// A new conversation; returns its id. [cropId] gives follow-ups their subject.
  Future<String> startSession({String? parcelId, String? cropId}) async {
    final res = await _api.authPost(ApiConfig.assistantSessions, {
      if (parcelId != null) 'parcelId': parcelId,
      if (cropId != null) 'cropId': cropId,
    });
    return (res['data'] as Map)['id'] as String;
  }

  Future<List<ChatMessage>> messages(String sessionId) async {
    final res = await _api.authGet(ApiConfig.assistantMessages(sessionId));
    return [
      for (final m in (res['data'] as List?) ?? const [])
        chatMessageFromJson((m as Map).cast<String, dynamic>()),
    ];
  }

  /// Ask a question. [scanId] attaches a disease scan the user just took.
  /// Throws [AppException] for a refusal before the answer starts.
  Stream<AssistantEvent> ask(String sessionId, String text, {String? scanId}) async* {
    final events = _api.authPostEvents(ApiConfig.assistantMessages(sessionId), {
      'text': text,
      if (scanId != null) 'scanId': scanId,
    });
    await for (final e in events) {
      final event = toAssistantEvent(e);
      if (event != null) yield event;
    }
  }
}

/// One SSE event of an answer as an [AssistantEvent]; null for an unknown kind.
AssistantEvent? toAssistantEvent(SseEvent e) {
  switch (e.event) {
    case 'meta':
      return AssistantMeta(
        intent: '${e.data['intent'] ?? ''}',
        lang: '${e.data['lang'] ?? 'en'}',
        route: '${e.data['route'] ?? ''}',
      );
    case 'token':
      return AssistantToken('${e.data['text'] ?? ''}');
    case 'done':
      final data = e.data['data'];
      return data is Map
          ? AssistantDone(AssistantReply.fromJson(data.cast<String, dynamic>()))
          : AssistantFailed('${e.data['message'] ?? ''}');
    case 'error':
      return AssistantFailed('${e.data['message'] ?? ''}');
  }
  return null;
}
