import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/support.dart';

/// Wraps `/support`: the help centre, and requests to the Cropsify team.
class SupportRepository {
  final ApiService _api;
  SupportRepository([ApiService? api]) : _api = api ?? ApiService();

  SupportTicket _ticket(Map<String, dynamic> res) =>
      SupportTicket.fromJson(res['data'] as Map<String, dynamic>);

  /// FAQs for this role, contact details and the count of open requests.
  /// Served from the offline copy when there is no signal, like every GET.
  Future<SupportHome> home() async {
    final res = await _api.authGet(ApiConfig.support);
    return SupportHome.fromJson(res['data'] as Map<String, dynamic>);
  }

  Future<List<SupportTicket>> tickets() async {
    final res = await _api.authGet(ApiConfig.supportTickets);
    return ((res['data'] as Map<String, dynamic>)['tickets'] as List)
        .map((e) => SupportTicket.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<SupportTicket> ticket(String id) async => _ticket(await _api.authGet(ApiConfig.supportTicket(id)));

  /// Upload a photo of the problem; its id goes with the request or reply.
  Future<String> uploadPhoto(String path) async {
    final res = await _api.authPostFile(
      ApiConfig.attachments,
      path,
      fieldName: 'file',
      fields: {'kind': 'support_photo'},
    );
    return ((res['data'] as Map<String, dynamic>)['attachment'] as Map<String, dynamic>)['id'].toString();
  }

  /// A photo on a request, to show it in the conversation.
  Future<List<int>> photoBytes(String attachmentId) =>
      _api.authGetBytes(ApiConfig.attachmentFile(attachmentId));

  /// The server sets priority, status and time; the app sends what was asked.
  Future<SupportTicket> create({
    required String topic,
    required String subject,
    required String message,
    required Map<String, Object?> diagnostics,
    String? attachmentId,
  }) async =>
      _ticket(await _api.authPost(ApiConfig.supportTickets, {
        'topic': topic,
        'subject': subject.trim(),
        'message': message.trim(),
        'diagnostics': diagnostics,
        if (attachmentId != null) 'attachmentId': attachmentId,
      }));

  Future<SupportTicket> reply(String id, String body, {String? attachmentId}) async =>
      _ticket(await _api.authPost(ApiConfig.supportReply(id), {
        'body': body.trim(),
        if (attachmentId != null) 'attachmentId': attachmentId,
      }));

  Future<SupportTicket> rate(String id, int rating, {String? note}) async =>
      _ticket(await _api.authPost(ApiConfig.supportRating(id), {
        'rating': rating,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      }));
}
