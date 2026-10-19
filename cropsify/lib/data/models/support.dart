/// Help & support (`/support`): the help centre, and requests to the Cropsify team.
library;

DateTime? _date(Object? v) => v == null ? null : DateTime.tryParse(v.toString())?.toLocal();

/// Null for a missing or blank value.
String? _text(Object? v) {
  final s = v?.toString().trim();
  return s == null || s.isEmpty ? null : s;
}

/// One question in the help centre. Urdu text is there for the worker app.
class SupportFaq {
  final String id;
  final String slug;

  /// 'getting_started', 'account', 'tasks', 'attendance_wages', 'finance',
  /// 'billing', 'farm' or 'app'.
  final String category;
  final String question;
  final String answer;
  final String? questionUr;
  final String? answerUr;

  const SupportFaq({
    required this.id,
    required this.slug,
    required this.category,
    required this.question,
    required this.answer,
    this.questionUr,
    this.answerUr,
  });

  factory SupportFaq.fromJson(Map<String, dynamic> j) => SupportFaq(
        id: j['id'].toString(),
        slug: j['slug']?.toString() ?? '',
        category: j['category']?.toString() ?? 'app',
        question: j['question']?.toString() ?? '',
        answer: j['answer']?.toString() ?? '',
        questionUr: _text(j['question_ur']),
        answerUr: _text(j['answer_ur']),
      );

  /// The question in the language the app is showing, English when there is no Urdu.
  String questionIn(String lang) => lang == 'ur' ? (questionUr ?? question) : question;
  String answerIn(String lang) => lang == 'ur' ? (answerUr ?? answer) : answer;

  /// Does this FAQ mention every word of [query]? Case-insensitive, both languages.
  bool matches(String query) {
    final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.length > 1);
    if (words.isEmpty) return false;
    final text = '$question $answer ${questionUr ?? ''} ${answerUr ?? ''}'.toLowerCase();
    return words.every(text.contains);
  }
}

/// How to reach a person — set on the server, so it changes without an app release.
class SupportContact {
  final String email;
  final String phone;
  final String hours;

  const SupportContact({required this.email, required this.phone, required this.hours});

  static const fallback = SupportContact(
    email: 'support@cropsify.pk',
    phone: '+923001234567',
    hours: 'Mon–Sat, 9 AM – 6 PM',
  );

  factory SupportContact.fromJson(Map<String, dynamic>? j) => j == null
      ? fallback
      : SupportContact(
          email: j['email']?.toString() ?? fallback.email,
          phone: j['phone']?.toString() ?? fallback.phone,
          hours: j['hours']?.toString() ?? fallback.hours,
        );
}

/// What the Help & support page opens with (`GET /support`).
class SupportHome {
  final SupportContact contact;
  final List<SupportFaq> faqs;

  /// Requests still waiting on someone (open or answered).
  final int activeTickets;

  const SupportHome({required this.contact, required this.faqs, this.activeTickets = 0});

  factory SupportHome.fromJson(Map<String, dynamic> j) => SupportHome(
        contact: SupportContact.fromJson(j['contact'] as Map<String, dynamic>?),
        faqs: (j['faqs'] as List? ?? const [])
            .map((e) => SupportFaq.fromJson(e as Map<String, dynamic>))
            .toList(),
        activeTickets: (j['activeTickets'] as num?)?.toInt() ?? 0,
      );
}

/// One line in a request's conversation.
class SupportMessage {
  final String id;
  final bool fromStaff;
  final String body;
  final String? attachmentId;
  final String authorName;
  final DateTime? createdAt;

  const SupportMessage({
    required this.id,
    required this.fromStaff,
    required this.body,
    this.attachmentId,
    this.authorName = '',
    this.createdAt,
  });

  factory SupportMessage.fromJson(Map<String, dynamic> j) => SupportMessage(
        id: j['id'].toString(),
        fromStaff: j['from_staff'] == true,
        body: j['body']?.toString() ?? '',
        attachmentId: j['attachment_id']?.toString(),
        authorName: j['author_name']?.toString() ?? '',
        createdAt: _date(j['created_at']),
      );
}

/// A request to the Cropsify team. Priority and status are the server's.
class SupportTicket {
  final String id;

  /// What people quote on the phone: "#1042".
  final int ref;
  final String topic;
  final String subject;

  /// 'urgent', 'medium' or 'low'.
  final String priority;

  /// 'open' (with the team), 'answered' (waiting on you) or 'resolved'.
  final String status;
  final int? rating;
  final DateTime? resolvedAt;
  final DateTime? lastMessageAt;
  final DateTime? createdAt;

  /// The last line said, and whether the team said it — the list row's preview.
  final String? lastMessage;
  final bool lastFromStaff;

  /// The whole conversation; empty in the list, filled on the detail.
  final List<SupportMessage> messages;

  const SupportTicket({
    required this.id,
    required this.ref,
    required this.topic,
    required this.subject,
    required this.priority,
    required this.status,
    this.rating,
    this.resolvedAt,
    this.lastMessageAt,
    this.createdAt,
    this.lastMessage,
    this.lastFromStaff = false,
    this.messages = const [],
  });

  factory SupportTicket.fromJson(Map<String, dynamic> j) => SupportTicket(
        id: j['id'].toString(),
        // BIGSERIAL arrives as a string from the pg driver.
        ref: int.tryParse(j['ref']?.toString() ?? '') ?? 0,
        topic: j['topic']?.toString() ?? 'other',
        subject: j['subject']?.toString() ?? '',
        priority: j['priority']?.toString() ?? 'low',
        status: j['status']?.toString() ?? 'open',
        rating: (j['rating'] as num?)?.toInt(),
        resolvedAt: _date(j['resolved_at']),
        lastMessageAt: _date(j['last_message_at']),
        createdAt: _date(j['created_at']),
        lastMessage: j['last_message']?.toString(),
        lastFromStaff: j['last_from_staff'] == true,
        messages: (j['messages'] as List? ?? const [])
            .map((e) => SupportMessage.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  bool get isResolved => status == 'resolved';

  /// The team has answered and is waiting on you.
  bool get awaitingYou => status == 'answered';

  String get statusLabel => switch (status) {
        'answered' => 'Replied — your turn',
        'resolved' => 'Resolved',
        _ => 'With the team',
      };

  /// [statusLabel] for the worker app in Urdu.
  String get statusLabelUr => switch (status) {
        'answered' => 'جواب آ گیا — اب آپ کی باری',
        'resolved' => 'حل ہو گیا',
        _ => 'ٹیم کے پاس',
      };

  /// [statusLabel] or [statusLabelUr].
  String statusIn(bool ur) => ur ? statusLabelUr : statusLabel;
}

/// The topics a request can be about, in the order the form offers them.
/// Keys match the server's `support_tickets.topic`.
const supportTopics = <({String key, String label})>[
  (key: 'app_problem', label: 'App not working'),
  (key: 'account', label: 'Login & account'),
  (key: 'sync', label: 'Data not syncing'),
  (key: 'tasks', label: 'Tasks & jobs'),
  (key: 'attendance_wages', label: 'Attendance & wages'),
  (key: 'finance', label: 'Expenses & budgets'),
  (key: 'billing', label: 'Payment & plan'),
  (key: 'farm', label: 'Crops, map & weather'),
  (key: 'feedback', label: 'Idea or feedback'),
  (key: 'other', label: 'Something else'),
];

String supportTopicLabel(String key) =>
    supportTopics.firstWhere((t) => t.key == key, orElse: () => (key: key, label: 'Something else')).label;

/// Topic names for the worker app in Urdu, by the same keys.
const _supportTopicsUr = {
  'app_problem': 'ایپ کام نہیں کر رہی',
  'account': 'سائن ان اور اکاؤنٹ',
  'sync': 'معلومات نہیں پہنچ رہیں',
  'tasks': 'کام',
  'attendance_wages': 'حاضری اور اجرت',
  'finance': 'خرچ اور بجٹ',
  'billing': 'ادائیگی اور پلان',
  'farm': 'فصل، نقشہ اور موسم',
  'feedback': 'مشورہ یا رائے',
  'other': 'کچھ اور',
};

/// [supportTopicLabel], in Urdu when [ur].
String supportTopicIn(String key, bool ur) => ur ? (_supportTopicsUr[key] ?? 'کچھ اور') : supportTopicLabel(key);
