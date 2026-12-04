import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/api/api_config.dart';
import '../../data/api/app_exception.dart';
import '../../l10n/l10n.dart';
import '../../data/models/support.dart';
import '../../state/app_state.dart';
import '../../manager_theme.dart';
// AppText.urdu: FAQs read in Urdu, which Lexend cannot draw.
import '../../theme.dart' show AppText;
import '../../widgets/common.dart';
import '../../widgets/manager_ui.dart';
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
  AppLocalizations get l => AppLocalizations.of(context);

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
            ? l.helpNoConnectionAnswersLoad
            : e.message);
      }
    }
  }

  SupportContact get _contact => _home?.contact ?? SupportContact.fallback;

  // ── Contact ────────────────────────────────────────────────────────────────

  Future<void> _call() async {
    final phone = _contact.phone;
    final ok = await _launch(Uri(scheme: 'tel', path: phone.replaceAll(' ', '')));
    if (!ok && mounted) showToast(context, l.helpNoPhoneAppFound(phone));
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
    if (!ok && mounted) showToast(context, l.helpNoEmailAppFound(email));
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
      showToast(context, l.helpSignInToSend);
      return;
    }
    if (app.isOffline) {
      showToast(context, l.helpNoConnectionCallEmail);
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

  /// The contact option last tapped, kept highlighted.
  String? _selected;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final lang = app.lang;
    final faqs = _home?.faqs ?? const <SupportFaq>[];
    final query = _search.text.trim();
    final worker = app.role == 'worker';

    // Quick ways to reach the team, as three big tiles. Talking is easier than
    // typing for many workers: Call goes first for them.
    final contacts = <Widget>[
      _quickTile(
        key: 'message',
        icon: Icons.chat_bubble_outline,
        label: l.helpMessageSupport,
        onTap: () => _message(),
      ),
      _quickTile(key: 'call', icon: Icons.call_outlined, label: l.helpCallUs, onTap: _call),
      _quickTile(key: 'email', icon: Icons.mail_outline, label: l.helpEmailUs, onTap: _email),
    ];
    if (worker) contacts.insert(0, contacts.removeAt(1));

    final children = <Widget>[
      // A friendly green welcome with the search in it.
      MCard(
        color: MColors.hero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const MIconBadge(Icons.support_agent, tone: MTone(Color(0x24FFFFFF), Colors.white)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(_ur ? 'ہم کیسے مدد کریں؟' : 'How can we help?',
                    style: _ur
                        ? AppText.urdu(size: 20, color: Colors.white, height: 1.7)
                        : MText.cardTitle(color: Colors.white).copyWith(fontSize: 19)),
              ),
            ]),
            const SizedBox(height: 14),
            _searchBox(),
          ],
        ),
      ),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < contacts.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(child: contacts[i]),
          ],
        ],
      ),
      // The number and address stay readable in case the phone cannot dial or mail.
      Text('${_contact.phone} · ${_contact.hours}\n${_contact.email}',
          textAlign: TextAlign.center, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
      if (app.isOffline) MBanner(l.helpNeedsConnectionCallEmail, kind: MBannerKind.offline),
      if (query.isNotEmpty)
        ..._searchResults(faqs, query, lang)
      else ...[
        if (_error != null) _notice(_error!, retry: app.isAuthenticated ? _load : null),
        if (_home == null && _error == null && app.isAuthenticated)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(
              child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
            ),
          ),
        ..._grouped(faqs, lang),
      ],
      MMenuGroup(
        title: l.helpStillNeedHelp,
        rows: [
          if (app.isAuthenticated)
            _row(
              key: 'requests',
              icon: Icons.inbox_outlined,
              title: l.helpRequests,
              desc: app.supportActive == 0 ? l.helpQuestionsHaveSentUs : l.helpOpenRequests(app.supportActive),
              highlight: app.supportActive > 0,
              onTap: _requests,
            ),
          _row(
            key: 'report',
            icon: Icons.bug_report_outlined,
            title: l.helpReportProblem,
            desc: l.helpSomethingNotWorkingPhones,
            onTap: () => _message(topic: 'app_problem', report: true),
          ),
        ],
      ),
      Text('Cropsify ${ApiConfig.appVersion}',
          textAlign: TextAlign.center, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) mGap,
          children[i],
        ],
      ],
    );
  }

  /// A big square contact tile: dark green icon, short label, highlighted
  /// while pressed and after it was last used.
  Widget _quickTile({required String key, required IconData icon, required String label, required VoidCallback onTap}) {
    final selected = _selected == key;
    return MCard(
      radius: MShape.tile,
      color: selected ? MColors.leafWash : MColors.card,
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
      onTap: () {
        setState(() => _selected = key);
        onTap();
      },
      child: Column(
        children: [
          MIconBadge(icon, tone: selected ? const MTone(MColors.forest, Colors.white) : MTone.leaf),
          const SizedBox(height: 8),
          // Every tile reserves exactly two lines for its label, so all three
          // come out the same height whether the label wraps or not.
          SizedBox(
            height: MediaQuery.textScalerOf(context).scale(13) * 1.4 * 2 + 4,
            child: Center(
              child: Text(label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: styleFor(label, MText.secondary(color: MColors.ink, weight: FontWeight.w600).copyWith(height: 1.4),
                      minUrdu: 13, height: 1.4)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _searchBox() => DecoratedBox(
        decoration: BoxDecoration(
          color: MColors.card,
          borderRadius: MShape.r(999),
        ),
        child: TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          style: MText.body(),
          cursorColor: MColors.forest,
          decoration: InputDecoration(
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            prefixIcon: const Icon(Icons.search, size: 20, color: MColors.forest),
            suffixIcon: _search.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close, size: 18, color: MColors.muted),
                    onPressed: () => setState(_search.clear),
                  ),
            hintText: l.helpSearchHelpEG,
            // One line, cut with "…", so the hint never runs out of the bar.
            hintMaxLines: 1,
            hintStyle: MText.body(color: MColors.muted).copyWith(overflow: TextOverflow.ellipsis),
            contentPadding: const EdgeInsets.symmetric(vertical: 17),
          ),
        ),
      );

  List<Widget> _searchResults(List<SupportFaq> faqs, String query, String lang) {
    final hits = faqs.where((f) => f.matches(query)).toList();
    if (hits.isEmpty) return [_notice(l.helpNoAnswersQueryYet(query))];
    return [
      _faqGroup(l.helpAnswerCount(hits.length), hits, lang),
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
      for (final c in cats) _faqGroup((_ur ? _categoryNamesUr[c] : _categoryNames[c]) ?? c, byCat[c]!, lang),
    ];
  }

  Widget _faqGroup(String title, List<SupportFaq> faqs, String lang) => MMenuGroup(
        title: title,
        rows: [
          for (final f in faqs) FaqTile(faq: f, lang: lang, open: _open.contains(f.id), onTap: () => _toggle(f.id)),
        ],
      );

  void _toggle(String id) => setState(() => _open.contains(id) ? _open.remove(id) : _open.add(id));

  Widget _notice(String text, {VoidCallback? retry}) => MBanner(
        text,
        kind: retry == null ? MBannerKind.info : MBannerKind.error,
        actionLabel: retry == null ? null : l.settingsTryAgain,
        onAction: retry,
      );

  Widget _row({
    required String key,
    required IconData icon,
    required String title,
    required String desc,
    required VoidCallback onTap,
    bool highlight = false,
  }) =>
      MMenuRow(
        icon: icon,
        selected: _selected == key,
        onTap: () {
          setState(() => _selected = key);
          onTap();
        },
        label: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: styleFor(title, MText.body(weight: FontWeight.w600), minUrdu: 15)),
              Text(desc,
                  style: styleFor(
                      desc,
                      MText.secondary(
                          color: highlight ? MColors.forest : MColors.muted,
                          weight: highlight ? FontWeight.w600 : FontWeight.w400),
                      minUrdu: 12)),
            ],
          ),
        ),
      );
}

/// A question that opens in place to show its answer, highlighted green while
/// open. Urdu text, when the app is in Urdu and the FAQ has it, is set
/// right-to-left in Nastaliq.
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
    return DecoratedBox(
      decoration: BoxDecoration(
        color: open ? MColors.leafWash : MColors.card,
        borderRadius: MShape.r(MShape.tile),
        border: Border.all(color: open ? const Color(0xFFB9D6C0) : MColors.cardBorder),
        boxShadow: MShape.shadow,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: MShape.r(MShape.tile),
          highlightColor: MColors.leafWash,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.help_outline, size: 20, color: MColors.forest),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        faq.questionIn(lang),
                        textDirection: urduQ ? TextDirection.rtl : TextDirection.ltr,
                        style: urduQ
                            ? AppText.urdu(size: 14, weight: FontWeight.w600, height: 1.9)
                            : MText.body(color: open ? MColors.forest : MColors.ink, weight: FontWeight.w600)
                                .copyWith(fontSize: 14),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Icon(open ? Icons.expand_less : Icons.expand_more, size: 22, color: MColors.forest),
                  ],
                ),
                if (open) ...[
                  const SizedBox(height: 8),
                  Text(
                    faq.answerIn(lang),
                    textDirection: urduA ? TextDirection.rtl : TextDirection.ltr,
                    style: urduA
                        ? AppText.urdu(size: 13.5, color: MColors.body, height: 2)
                        : MText.secondary(color: MColors.body).copyWith(fontSize: 14),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
