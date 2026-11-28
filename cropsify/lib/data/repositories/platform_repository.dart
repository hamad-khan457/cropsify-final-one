import '../api/api_config.dart';
import '../api/api_service.dart';
import '../models/platform_models.dart';

/// Wraps `/moderation`, `/announcements` and `/settings/client`: what the
/// platform's admins decide that reaches the app.
class PlatformRepository {
  final ApiService _api;
  PlatformRepository([ApiService? api]) : _api = api ?? ApiService();

  /// Report someone else's message, profile photo or rating comment.
  /// Returns true when this user had already reported it.
  Future<bool> report({required String entityType, required String entityId, required String reason}) async {
    final res = await _api.authPost(ApiConfig.moderationReports, {
      'entityType': entityType,
      'entityId': entityId,
      'reason': reason.trim(),
    });
    return (res['data'] as Map<String, dynamic>)['alreadyReported'] == true;
  }

  Future<List<ModerationNotice>> myNotices() async {
    final res = await _api.authGet(ApiConfig.moderationMine);
    return ((res['data'] as Map<String, dynamic>)['notices'] as List? ?? const [])
        .map((e) => ModerationNotice.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> appeal(String reportId, String text) =>
      _api.authPost(ApiConfig.moderationAppeal(reportId), {'text': text.trim()});

  Future<List<Announcement>> activeAnnouncements() async {
    final res = await _api.authGet(ApiConfig.announcementsActive);
    return ((res['data'] as Map<String, dynamic>)['announcements'] as List? ?? const [])
        .map((e) => Announcement.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> dismissAnnouncement(String id) => _api.authPost(ApiConfig.announcementDismiss(id), {});

  /// The admin-set values the app acts on (today: the scan low-confidence threshold).
  Future<Map<String, dynamic>> clientSettings() async {
    final res = await _api.authGet(ApiConfig.clientSettings);
    return res['data'] as Map<String, dynamic>;
  }
}
