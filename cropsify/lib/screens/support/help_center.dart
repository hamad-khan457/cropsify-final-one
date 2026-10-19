import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/api/api_config.dart';
import '../../data/api/app_exception.dart';
import '../../data/models/support.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'new_ticket_screen.dart';
import 'support_tickets_screen.dart';

/// Help & support — self-service first, then a person.
///
/// 1. Search, and "Getting started" for this role, answer most questions on the
///    spot (FAQs come from the server, so the team can improve them any time).
/// 2. "Your requests" — earlier questions to the team, with their replies.
/// 3. Still stuck: message the team, call, or email. Workers see Call first —
///    talking is easier than typing for many of them.
/// 4. Report a problem — the phone's details go with it automatically.
///
/// Rendered inside the settings page's list, so it is a column, not a scroll view.
class HelpCenter extends StatefulWidget {
  const HelpCenter({super.key});

  @override
  State<HelpCenter> createState() => _HelpCenterState();
}

class _HelpCenterState extends State<HelpCenter> {
  SupportHome? _home;
  String? _error;
  final _search = TextEditingController();
  final Set<String> _open = {};

  static const _categoryNames = {
    'getting_started': 'Getting started',
    'account': 'Login & account',
    'tasks': 'Tasks & jobs',
    'attendance_wages': 'Attendance & wages',
    'finance': 'Expenses & budgets',
    'billing': 'Payment & plan',
    'farm': 'Crops, map & weather',
    'app': 'Using the app',
  };

  static const _categoryNamesUr = {
    'getting_started': 'شروعات',
    'account': 'سائن ان اور اکاؤنٹ',
    'tasks': 'کام',
    'attendance_wages': 'حاضری اور اجرت',
    'finance': 'خرچ اور بجٹ',
    'billing': 'ادائیگی اور پلان',
    'farm': 'فصل، نقشہ اور موسم',
    'app': 'ایپ کا استعمال',
  };

  /// The worker app in Urdu (see [AppState.workerUrdu]).
  bool get _ur => context.read<AppState>().workerUrdu;
  String _t(String en, String ur) => _ur ? ur : en;

  @override
  void initState() {
    super.initState();
    if (context.read<AppState>().isAuthenticated) _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final h = await context.read<AppState>().supportHome();
      if (mounted) setState(() => _home = h);
    } on AppException catch (e) {
      if (mounted) {
        setState(() => _error = e.isNetwork
            ? _t('No connection — the answers will load when you are back online. You can still call or email us.',
                'سگنل نہیں — سگنل آنے پر جواب نظر آئیں گے۔ آپ پھر بھی ہمیں فون یا ای میل کر سکتے ہیں۔')
            : e.message);
      }
    }
  }

  SupportContact get _contact => _home?.contact ?? SupportContact.fallback;

  // ── Contact ────────────────────────────────────────────────────────────────

  Future<void> _call() async {
    final phone = _contact.phone;
    final ok = await _launch(Uri(scheme: 'tel', path: phone.replaceAll(' ', '')));
    if (!ok && mounted) showToast(context, _t('No phone app found — call $phone', 'فون ایپ نہیں ملی — اس نمبر پر کال کریں: $phone'));
  }

  /// The mail app, with a subject and the phone's details already written in,
  /// so the team can help without asking which phone or version.
  Future<void> _email() async {
    final app = context.read<AppState>();
    final d = await app.supportDiagnostics();
    final body = [
      '',
      '',
      '— Please keep the lines below, they help us find the problem —',
      if (app.user?.email != null) 'Account: ${app.user!.email} (${app.role})',
      'Phone: ${[d['device'], d['os']].whereType<String>().join(' · ')}',
      'App: ${d['appVersion']}',
    ].join('\n');
    final email = _contact.email;
    final uri = Uri(
      scheme: 'mailto',
      path: email,
      // Built by hand: Uri.queryParameters encodes spaces as '+', and mail apps
      // show the plus signs.
      query: 'subject=${Uri.encodeComponent('Cropsify support')}&body=${Uri.encodeComponent(body)}',
    );
    final ok = await _launch(uri);
    if (!ok && mounted) showToast(context, _t('No email app found — write to $email', 'ای میل ایپ نہیں ملی — یہاں لکھیں: $email'));
  }

  Future<bool> _launch(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  void _message({String? topic, bool report = false}) {
    final app = context.read<AppState>();
    if (!app.isAuthenticated) {
      showToast(context, _t('Sign in to send us a request — or call or email us', 'درخواست بھیجنے کے لیے سائن ان کریں — یا فون یا ای میل کریں'));
      return;
    }
    if (app.isOffline) {
      showToast(context, _t('No connection — call or email us instead', 'سگنل نہیں — فون یا ای میل کریں'));
      return;
    }
    Navigator.of(context)
        .push(MaterialPageRoute(
          builder: (_) => NewTicketScreen(
            faqs: _home?.faqs ?? const [],
            initialTopic: topic,
            report: report,
          ),
        ))
        .then((_) => _refreshCount());
  }

  void _requests() {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => SupportTicketsScreen(faqs: _home?.faqs ?? const [])))
        .then((_) => _refreshCount());
  }

  /// The open count may have changed in there; the FAQs have not.
  Future<void> _refreshCount() async {
    try {
      final h = await context.read<AppState>().supportHome();
      if (mounted) setState(() => _home = h);
    } catch (_) {}
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final lang = app.lang;
    final faqs = _home?.faqs ?? const <SupportFaq>[];
    final query = _search.text.trim();
    final worker = app.role == 'worker';

    final contactRows = <Widget>[
      _row(
        icon: Icons.chat_bubble_outline,
        title: _t('Message support', 'ہمیں پیغام بھیجیں'),
        desc: app.isOffline
            ? _t('Needs a connection — call or email instead', 'سگنل چاہیے — فون یا ای میل کریں')
            : _t('We reply here in the app', 'ہم یہیں ایپ میں جواب دیتے ہیں'),
        onTap: () => _message(),
      ),
      _row(
        icon: Icons.call_outlined,
        title: _t('Call us', 'ہمیں فون کریں'),
        desc: '${_contact.phone} · ${_contact.hours}',
        onTap: _call,
      ),
      _row(
        icon: Icons.mail_outline,
        title: _t('Email us', 'ہمیں ای میل کریں'),
        desc: _contact.email,
        onTap: _email,
      ),
    ];
    // Talking is easier than typing for many workers: Call goes first.
    if (worker) contactRows.insert(0, contactRows.removeAt(1));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _searchBox(),
        const SizedBox(height: 18),
        if (query.isNotEmpty)
          ..._searchResults(faqs, query, lang)
        else ...[
          if (_error != null) _notice(_error!, retry: app.isAuthenticated ? _load : null),
          if (_home == null && _error == null && app.isAuthenticated)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(
                child: SizedBox(
                    width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest)),
              ),
            ),
          ..._grouped(faqs, lang),
        ],
        if (app.isAuthenticated) ...[
          const SizedBox(height: 22),
          Kicker(_t('Your requests', 'آپ کی درخواستیں'), size: 9, track: .2),
          const SizedBox(height: 4),
          _row(
            icon: Icons.inbox_outlined,
            title: _t('Your requests', 'آپ کی درخواستیں'),
            desc: app.supportActive == 0
                ? _t('Questions you have sent us, and our replies', 'آپ کے سوال اور ہمارے جواب')
                : _t('${app.supportActive} open — tap to see replies', '${app.supportActive} کھلی — جواب دیکھنے کے لیے دبائیں'),
            highlight: app.supportActive > 0,
            onTap: _requests,
          ),
        ],
        const SizedBox(height: 22),
        Kicker(_t('Still need help?', 'اور مدد چاہیے؟'), size: 9, track: .2),
        const SizedBox(height: 4),
        ...contactRows,
        _row(
          icon: Icons.bug_report_outlined,
          title: _t('Report a problem', 'مسئلہ بتائیں'),
          desc: _t('Something not working? Your phone’s details are sent with it',
              'کچھ کام نہیں کر رہا؟ آپ کے فون کی تفصیل ساتھ بھیجی جاتی ہے'),
          onTap: () => _message(topic: 'app_problem', report: true),
        ),
        const SizedBox(height: 14),
        Text('Cropsify ${ApiConfig.appVersion}',
            textAlign: TextAlign.center,
            style: AppText.sans(size: 10.5, color: AppColors.faint, weight: FontWeight.w400)),
      ],
    );
  }

  Widget _searchBox() => TextField(
        controller: _search,
        onChanged: (_) => setState(() {}),
        style: AppText.sans(size: 14, weight: FontWeight.w400),
        cursorColor: AppColors.brass,
        decoration: InputDecoration(
          isDense: true,
          prefixIcon: const Icon(Icons.search, size: 18, color: AppColors.faint),
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close, size: 16, color: AppColors.faint),
                  onPressed: () => setState(_search.clear),
                ),
          hintText: _t('Search help — e.g. password, attendance', 'مدد تلاش کریں — مثلاً حاضری، اجرت'),
          hintStyle: AppText.sans(size: 13.5, color: AppColors.faint, weight: FontWeight.w400),
          filled: true,
          fillColor: AppColors.field,
          contentPadding: const EdgeInsets.symmetric(vertical: 14),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(3), borderSide: const BorderSide(color: AppColors.line)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(3), borderSide: const BorderSide(color: AppColors.line)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(3), borderSide: const BorderSide(color: AppColors.brass)),
        ),
      );

  List<Widget> _searchResults(List<SupportFaq> faqs, String query, String lang) {
    final hits = faqs.where((f) => f.matches(query)).toList();
    if (hits.isEmpty) {
      return [
        _notice(_t('No answers for “$query” yet. Ask us below — we usually reply within a working day.',
            '“$query” کا ابھی کوئی جواب نہیں۔ نیچے ہم سے پوچھیں — ہم عموماً ایک کاروباری دن میں جواب دیتے ہیں۔')),
      ];
    }
    return [
      Kicker(_t('${hits.length} answer${hits.length == 1 ? '' : 's'}', '${hits.length} جواب'), size: 9, track: .2),
      const SizedBox(height: 4),
      for (final f in hits) FaqTile(faq: f, lang: lang, open: _open.contains(f.id), onTap: () => _toggle(f.id)),
    ];
  }

  /// Getting started first, then the rest by topic.
  List<Widget> _grouped(List<SupportFaq> faqs, String lang) {
    final order = _categoryNames.keys.toList();
    final byCat = <String, List<SupportFaq>>{};
    for (final f in faqs) {
      byCat.putIfAbsent(f.category, () => []).add(f);
    }
    final cats = byCat.keys.toList()..sort((a, b) => order.indexOf(a).compareTo(order.indexOf(b)));
    return [
      for (final c in cats) ...[
        if (c != cats.first) const SizedBox(height: 22),
        Kicker((_ur ? _categoryNamesUr[c] : _categoryNames[c]) ?? c, size: 9, track: .2, color: c == 'getting_started' ? AppColors.brass : AppColors.faint),
        const SizedBox(height: 4),
        for (final f in byCat[c]!)
          FaqTile(faq: f, lang: lang, open: _open.contains(f.id), onTap: () => _toggle(f.id)),
      ],
    ];
  }

  void _toggle(String id) => setState(() => _open.contains(id) ? _open.remove(id) : _open.add(id));

  Widget _notice(String text, {VoidCallback? retry}) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(border: Border.all(color: AppColors.line)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text,
                style: styleFor(text, AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.5),
                    minUrdu: 13)),
            if (retry != null) TextButton(onPressed: retry, child: Text(_t('Try again', 'دوبارہ کوشش کریں'))),
          ],
        ),
      );

  Widget _row({
    required IconData icon,
    required String title,
    required String desc,
    required VoidCallback onTap,
    bool highlight = false,
  }) =>
      InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
          child: Row(
            children: [
              Icon(icon, size: 18, color: highlight ? AppColors.brass : AppColors.moss),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: styleFor(title, AppText.sans(size: 13.5, weight: FontWeight.w600), minUrdu: 15)),
                    const SizedBox(height: 2),
                    Text(desc,
                        style: styleFor(
                            desc,
                            AppText.sans(
                                size: 11.5,
                                color: highlight ? AppColors.brassDeep : AppColors.muted,
                                weight: highlight ? FontWeight.w600 : FontWeight.w400),
                            minUrdu: 12)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              const Icon(Icons.chevron_right, size: 16, color: Color(0xFFC3CBC4)),
            ],
          ),
        ),
      );
}

/// A question that opens in place to show its answer. Urdu text, when the app
/// is in Urdu and the FAQ has it, is set right-to-left in Nastaliq.
class FaqTile extends StatelessWidget {
  final SupportFaq faq;
  final String lang;
  final bool open;
  final VoidCallback onTap;

  const FaqTile({super.key, required this.faq, required this.lang, required this.open, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final urduQ = lang == 'ur' && faq.questionUr != null;
    final urduA = lang == 'ur' && faq.answerUr != null;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 2),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    faq.questionIn(lang),
                    textDirection: urduQ ? TextDirection.rtl : TextDirection.ltr,
                    style: urduQ
                        ? AppText.urdu(size: 14, weight: FontWeight.w600, height: 1.9)
                        : AppText.sans(size: 13.5, weight: FontWeight.w600, height: 1.4),
                  ),
                ),
                const SizedBox(width: 10),
                Icon(open ? Icons.remove : Icons.add, size: 16, color: AppColors.brass),
              ],
            ),
            if (open) ...[
              const SizedBox(height: 8),
              Text(
                faq.answerIn(lang),
                textDirection: urduA ? TextDirection.rtl : TextDirection.ltr,
                style: urduA
                    ? AppText.urdu(size: 13.5, color: AppColors.body, height: 2)
                    : AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.6),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
