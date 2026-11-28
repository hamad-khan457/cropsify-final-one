/// What the platform's admins tell the app: announcements, moderation
/// decisions about the user's own content, and the few settings the app acts on.
library;

DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();

/// A banner from GET /announcements/active (FR10.14). The server has already
/// picked the language: a worker gets the Urdu body when the admin wrote one,
/// and [lang] says which it is so the banner can lay it out right to left.
class Announcement {
  final String id;
  final String title;
  final String body;
  final String lang;

  const Announcement({required this.id, required this.title, required this.body, this.lang = 'en'});

  bool get isUrdu => lang == 'ur';

  factory Announcement.fromJson(Map<String, dynamic> j) => Announcement(
        id: '${j['id']}',
        title: j['title'] as String? ?? '',
        body: j['body'] as String? ?? '',
        lang: j['lang'] as String? ?? 'en',
      );
}

/// A moderator's warning or hide on something the user wrote (FE-2), from
/// GET /moderation/mine. [canAppeal] is decided by the server: one appeal, ever.
class ModerationNotice {
  final String id;
  final String entityLabel;

  /// 'warn' or 'hide'.
  final String action;

  /// actioned · appealed · upheld · overturned
  final String status;
  final String? reason;
  final DateTime? decidedAt;
  final String? appealText;
  final String? appealNote;
  final bool canAppeal;

  /// The content as written — the author may see their own hidden words.
  final String? contentText;

  const ModerationNotice({
    required this.id,
    required this.entityLabel,
    required this.action,
    required this.status,
    this.reason,
    this.decidedAt,
    this.appealText,
    this.appealNote,
    this.canAppeal = false,
    this.contentText,
  });

  bool get isHide => action == 'hide';

  factory ModerationNotice.fromJson(Map<String, dynamic> j) => ModerationNotice(
        id: '${j['id']}',
        entityLabel: j['entityLabel'] as String? ?? '',
        action: j['action'] as String? ?? 'warn',
        status: j['status'] as String? ?? 'actioned',
        reason: j['reason'] as String?,
        decidedAt: _date(j['decidedAt']),
        appealText: j['appealText'] as String?,
        appealNote: j['appealNote'] as String?,
        canAppeal: j['canAppeal'] == true,
        contentText: (j['content'] as Map<String, dynamic>?)?['text'] as String?,
      );
}
