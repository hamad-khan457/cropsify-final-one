import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/api/app_exception.dart';
import '../../l10n/l10n.dart';
import '../../data/models/support.dart';
import '../../state/app_state.dart';
import '../../manager_theme.dart';
// AppText.urdu: workers read their requests in Urdu, which Lexend cannot draw.
import '../../theme.dart' show AppText;
import '../../widgets/common.dart' show styleFor;
import '../../widgets/manager_ui.dart';
import 'new_ticket_screen.dart';
import 'support_ticket_screen.dart';

/// Every request sent to the Cropsify team: the ones waiting on you first.
class SupportTicketsScreen extends StatefulWidget {
  final List<SupportFaq> faqs;
  const SupportTicketsScreen({super.key, this.faqs = const []});

  @override
  State<SupportTicketsScreen> createState() => _SupportTicketsScreenState();
}

class _SupportTicketsScreenState extends State<SupportTicketsScreen> {
  List<SupportTicket>? _tickets;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// The worker app in Urdu (see [AppState.workerUrdu]).
  bool get _ur => context.read<AppState>().workerUrdu;
  AppLocalizations get l => AppLocalizations.of(context);

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await context.read<AppState>().supportTickets();
      if (mounted) setState(() => _tickets = list);
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.isNetwork ? l.ticketsConnectInternetSeeRequests : e.message);
    }
  }

  void _open(SupportTicket t) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => SupportTicketScreen(ticketId: t.id, initial: t)))
      .then((_) => _load());

  void _new() => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => NewTicketScreen(faqs: widget.faqs)))
      .then((_) => _load());

  /// The request last opened, kept highlighted.
  String? _selected;

  @override
  Widget build(BuildContext context) {
    final tickets = _tickets;
    final ur = context.watch<AppState>().workerUrdu;
    return MPage(
      title: l.helpRequests,
      onRefresh: _load,
      bottom: MPrimaryButton(label: l.ticketsNewRequest, icon: Icons.add, onTap: _new),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(l.ticketsHelpSupport,
              style: ur ? AppText.urdu(size: 13, color: MColors.muted, height: 1.8) : MText.secondary()),
        ),
        if (_error != null && tickets == null)
          MBanner(_error!, kind: MBannerKind.error, actionLabel: l.settingsTryAgain, onAction: _load)
        else if (tickets == null)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(30),
              child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
            ),
          )
        else if (tickets.isEmpty)
          MEmptyState(
            icon: Icons.inbox_outlined,
            message: '${l.ticketsNoRequestsYet}\n${l.ticketsWhenMessageUsConversation}',
          )
        else
          for (final t in tickets) _ticketRow(t),
      ],
    );
  }

  Widget _ticketRow(SupportTicket t) {
    final tone = t.awaitingYou
        ? MTone.amber
        : t.isResolved
            ? MTone.neutral
            : MTone.leaf;
    final preview = t.lastMessage == null
        ? null
        : '${t.lastFromStaff ? l.ticketsSupport : l.ticketsYou}${t.lastMessage!.replaceAll('\n', ' ')}';
    final selected = _selected == t.id;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: selected ? MColors.leafWash : MColors.card,
        borderRadius: MShape.r(MShape.tile),
        border: Border.all(color: selected ? const Color(0xFFB9D6C0) : MColors.cardBorder),
        boxShadow: MShape.shadow,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: MShape.r(MShape.tile),
          highlightColor: MColors.leafWash,
          onTap: () {
            setState(() => _selected = t.id);
            _open(t);
          },
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MIconBadge(t.isResolved ? Icons.check_circle_outline : Icons.support_agent,
                    tone: selected ? const MTone(MColors.forest, Colors.white) : MTone.leaf, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Flexible(child: MPill('#${t.ref} · ${t.statusIn(_ur)}', tone: tone)),
                        const SizedBox(width: 8),
                        Text(supportWhen(t.lastMessageAt, ur: _ur),
                            style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                      ]),
                      const SizedBox(height: 4),
                      Text(t.subject,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: styleFor(t.subject,
                              MText.body(weight: t.awaitingYou ? FontWeight.w700 : FontWeight.w600))),
                      if (preview != null)
                        Text(preview,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: styleFor(preview, MText.secondary())),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: MColors.forest),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "9:41 AM" today, "Yesterday", "12 Oct" before that. [ur] says "کل" for
/// yesterday and keeps the digits; month names stay as they are.
String supportWhen(DateTime? at, {bool ur = false}) {
  if (at == null) return '';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(at.year, at.month, at.day);
  if (day == today) {
    final hh = at.hour % 12 == 0 ? 12 : at.hour % 12;
    return '$hh:${at.minute.toString().padLeft(2, '0')} ${at.hour < 12 ? 'AM' : 'PM'}';
  }
  if (day == today.subtract(const Duration(days: 1))) {
    // Called outside any widget (list rows, the ticket header), so it looks the
    // word up by language rather than from a BuildContext.
    return lookupAppLocalizations(Locale(ur ? 'ur' : 'en')).ticketsYesterday;
  }
  return '${at.day} ${months[at.month - 1]}';
}
